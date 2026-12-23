//! Reaching an iPhone: pairing, the RemotePairing tunnel, installed apps,
//! app containers and location simulation.

use std::net::{IpAddr, Ipv4Addr};
use std::path::Path;
use std::sync::OnceLock;
use std::time::Duration;

use idevice::afc::opcode::AfcFopenMode;
use idevice::dvt::location_simulation::LocationSimulationClient;
use idevice::dvt::remote_server::RemoteServerClient;
use idevice::house_arrest::HouseArrestClient;
use idevice::installation_proxy::InstallationProxyClient;
use idevice::mobile_image_mounter::ImageMounter;
use idevice::remote_pairing::{
    PairableHost, PairableHostInfo, RemotePairingClient, RpPairingFile, RpPairingSocket,
    connect_tls_psk_tunnel_native,
};
use idevice::rsd::RsdHandshake;
use idevice::tcp::handle::AdapterHandle;
use idevice::RsdService;
use serde_json::{Value, json};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::{Mutex, mpsc, oneshot};

use crate::{Events, Result, fail, text};

/// The port iOS serves RemotePairing on.
const REMOTE_PAIRING_PORT: u16 = 49152;

pub struct Tunnel {
    pub adapter: AdapterHandle,
    pub rsd: RsdHandshake,
}

impl Tunnel {
    pub fn property(&self, key: &str) -> Result<String> {
        self.rsd
            .properties
            .get(key)
            .and_then(|v| v.as_string())
            .map(str::to_string)
            .ok_or_else(|| format!("the iPhone did not report {key}"))
    }
}

async fn open(host: &str, port: u16) -> Result<TcpStream> {
    tokio::time::timeout(Duration::from_secs(8), TcpStream::connect((host, port)))
        .await
        .map_err(|_| format!("no answer from {host}:{port}"))?
        .map_err(fail("connect"))
}

/// Verifies an existing pairing and opens the tunnel. It never starts a new
/// pairing, so it cannot raise a prompt on the iPhone.
pub async fn tunnel(host: &str, pairing_path: &str) -> Result<Tunnel> {
    let mut pairing = RpPairingFile::read_from_file(pairing_path)
        .await
        .map_err(fail("this needs a remote pairing (RPPairing) file"))?;
    let socket = RpPairingSocket::new(open(host, REMOTE_PAIRING_PORT).await?);
    let mut client = RemotePairingClient::new(socket, "UnifiedSideload");
    client.attempt_pair_verify().await.map_err(fail("pair verify"))?;
    client
        .validate_pairing(&mut pairing)
        .await
        .map_err(fail("the iPhone rejected the pairing file"))?;
    let port = client.create_tcp_listener().await.map_err(fail("tunnel listener"))?;

    let tunnel = connect_tls_psk_tunnel_native(open(host, port).await?, client.encryption_key())
        .await
        .map_err(fail("tunnel"))?;
    let ours: IpAddr = tunnel.info.client_address.parse().map_err(fail("tunnel address"))?;
    let theirs: IpAddr = tunnel.info.server_address.parse().map_err(fail("tunnel address"))?;
    let rsd_port = tunnel.info.server_rsd_port;

    let stream = Box::new(tunnel.into_inner());
    let mut adapter = idevice::tcp::adapter::Adapter::new(stream, ours, theirs).to_async_handle();
    let rsd_stream = adapter.connect(rsd_port).await.map_err(fail("service discovery"))?;
    let rsd = RsdHandshake::new(rsd_stream).await.map_err(fail("service discovery"))?;
    Ok(Tunnel { adapter, rsd })
}

/// Waits for the other iPhone to pick this one under
/// Settings > Privacy & Security > Developer Mode (iOS 27) and enter the PIN.
pub async fn pair_host(request: &Value, events: Events) -> Result<Value> {
    let name = text(request, "name")?;
    let out = text(request, "out_path")?;
    let listener = TcpListener::bind((Ipv4Addr::UNSPECIFIED, 0)).await.map_err(fail("listen"))?;
    let port = listener.local_addr().map_err(fail("listen"))?.port();

    // Give every pairing attempt its own identity. The same name or serial
    // would collide with siboot or an older paired host entry in Settings ›
    // Privacy & Security › Developer Mode › Paired Devices.
    let stamp = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    let unique = format!("{name} {}{}", std::process::id(), stamp as u32);
    let mut pairing = RpPairingFile::generate(unique.as_str());
    let mut info = PairableHostInfo::generate(unique.as_str(), "Mac17,7");
    let identifier = pairing.identifier().to_string();
    info.identifier = identifier.clone();
    info.udid = format!("{:012X}{:08X}", stamp as u64, (stamp >> 64) as u32);
    let records: Vec<Value> = info
        .mdns_txt_records(&identifier)
        .into_iter()
        .map(|(key, value)| json!([key, value]))
        .collect();
    // Swift publishes the Bonjour record, so no multicast entitlement is needed.
    events.ask(json!({ "event": "advertise", "identifier": identifier, "port": port, "txt": records }));

    let (stream, peer) = tokio::time::timeout(Duration::from_secs(180), listener.accept())
        .await
        .map_err(|_| "no iPhone connected within three minutes".to_string())?
        .map_err(fail("accept"))?;

    let mut host = PairableHost::new(RpPairingSocket::new_device(stream), info);
    let device = tokio::time::timeout(
        Duration::from_secs(120),
        host.accept(&mut pairing, |pin| {
            events.ask(json!({ "event": "pin", "pin": pin }));
            std::future::ready(())
        }),
    )
    .await
    .map_err(|_| "pairing timed out".to_string())?
    .map_err(fail("pairing"))?;

    pairing.write_to_file(out).await.map_err(fail("save pairing file"))?;
    Ok(json!({ "host": peer.ip().to_string(), "name": device.name, "model": device.model }))
}

/// Sideloaded apps only: those installed with a provisioning profile.
pub async fn apps(request: &Value) -> Result<Value> {
    let mut tunnel = tunnel(text(request, "host")?, text(request, "pairing_path")?).await?;
    let mut proxy = InstallationProxyClient::connect_rsd(&mut tunnel.adapter, &mut tunnel.rsd)
        .await
        .map_err(fail("app list"))?;
    let installed = proxy.get_apps(Some("User"), None).await.map_err(fail("app list"))?;

    let mut list: Vec<Value> = installed
        .into_iter()
        .filter_map(|(bundle_id, value)| {
            let app = value.as_dictionary()?;
            let text = |key: &str| app.get(key).and_then(|v| v.as_string()).unwrap_or("");
            let signer = text("SignerIdentity");
            let development = signer.starts_with("Apple Development")
                || signer.starts_with("iPhone Developer")
                || app.get("ProfileValidated").and_then(|v| v.as_boolean()).unwrap_or(false);
            if !development {
                return None;
            }
            let memory = app
                .get("Entitlements")
                .and_then(|v| v.as_dictionary())
                .and_then(|e| e.get("com.apple.developer.kernel.increased-memory-limit"))
                .and_then(|v| v.as_boolean())
                .unwrap_or(false);
            let name = match text("CFBundleDisplayName") {
                "" => text("CFBundleName"),
                display => display,
            };
            Some(json!({ "bundle_id": bundle_id, "name": name, "increased_memory": memory }))
        })
        .collect();
    list.sort_by_key(|a| a["name"].as_str().unwrap_or("").to_lowercase());
    Ok(Value::Array(list))
}

/// Writes one file into a development-signed app's container.
pub async fn write_to_app(tunnel: &mut Tunnel, bundle_id: &str, path: &str, bytes: &[u8]) -> Result<()> {
    let house = HouseArrestClient::connect_rsd(&mut tunnel.adapter, &mut tunnel.rsd)
        .await
        .map_err(fail("file service"))?;
    let mut afc = house.vend_container(bundle_id).await.map_err(fail("app container"))?;

    let mut folder = String::new();
    let parent = Path::new(path).parent().and_then(|p| p.to_str()).unwrap_or("");
    for part in parent.split('/').filter(|p| !p.is_empty()) {
        folder.push('/');
        folder.push_str(part);
        // Fails when the folder exists; the open below reports real problems.
        let _ = afc.mk_dir(folder.clone()).await;
    }
    let mut file = afc.open(path, AfcFopenMode::WrOnly).await.map_err(fail("create file"))?;
    file.write_entire(bytes).await.map_err(fail("write file"))?;
    file.close().await.map_err(fail("close file"))?;
    Ok(())
}

// ---------------------------------------------------------------- location

enum Command {
    Set(f64, f64, oneshot::Sender<Result<()>>),
    Clear(oneshot::Sender<Result<()>>),
}

/// iOS keeps a simulated position only while the session that set it is open,
/// so one task owns the connection until "clear".
fn location_session() -> &'static Mutex<Option<mpsc::Sender<Command>>> {
    static SESSION: OnceLock<Mutex<Option<mpsc::Sender<Command>>>> = OnceLock::new();
    SESSION.get_or_init(Default::default)
}

fn mounted_image_types(entries: &[plist::Value]) -> Vec<String> {
    let mut types = Vec::new();
    for entry in entries {
        let Some(dictionary) = entry.as_dictionary() else { continue };
        if let Some(kind) = dictionary.get("ImageType").and_then(|value| value.as_string()) {
            types.push(kind.to_string());
            continue;
        }
        for value in dictionary.values().filter_map(|value| value.as_string()) {
            if value.contains("Developer") || value.contains("Personalized") {
                types.push(value.to_string());
                break;
            }
        }
    }
    types
}

/// Keeps the real device error code and adds the checks the user can act on.
fn mount_failure(error: &idevice::IdeviceError, developer_mode: Option<bool>) -> String {
    let raw = format!("{error}");
    let debug = format!("{error:?}");
    let code = match error {
        idevice::IdeviceError::UnknownErrorType(code) => code.clone(),
        _ => String::new(),
    };
    let mut parts = vec![format!("mount developer disk image failed: {raw}")];
    if !code.is_empty() {
        parts.push(format!("device error code: {code}"));
    }
    parts.push(format!("device error detail: {debug}"));
    match error {
        idevice::IdeviceError::DeviceLocked => parts.push(
            "The iPhone is locked. Unlock it and keep it unlocked while applying a position.".to_string(),
        ),
        idevice::IdeviceError::DeveloperModeNotEnabled => parts.push(
            "Developer Mode is not enabled. Turn it on in Settings → Privacy & Security → Developer Mode, then restart the iPhone if iOS asks.".to_string(),
        ),
        idevice::IdeviceError::ImageNotMounted => parts.push(
            "No personalized developer disk image is mounted. Keep Extra Tools open and tap Apply position again. If it still fails, reset the tunnel and re-pair the iPhone.".to_string(),
        ),
        _ => {}
    }
    match developer_mode {
        Some(false) => parts.push(
            "Developer Mode status is OFF. Turn it on in Settings → Privacy & Security → Developer Mode.".to_string(),
        ),
        Some(true) => parts.push("Developer Mode status is ON.".to_string()),
        None => {}
    }
    parts.push(
        "Keep the iPhone unlocked, verify Developer Mode in Settings → Privacy & Security → Developer Mode, then tap Apply position again. If it still fails, reset the tunnel and re-pair the iPhone.".to_string(),
    );
    parts.join(" ")
}

async fn mount_developer_image(tunnel: &mut Tunnel, ddi_dir: &Path) -> Result<()> {
    let mut mounter = ImageMounter::connect_rsd(&mut tunnel.adapter, &mut tunnel.rsd)
        .await
        .map_err(fail("image mounter"))?;

    // Verify whether a personalized image is already mounted first. Do not
    // remount over a working image.
    match mounter.lookup_image("Personalized").await {
        Ok(_) => return Ok(()),
        Err(error @ idevice::IdeviceError::DeviceLocked)
        | Err(error @ idevice::IdeviceError::DeveloperModeNotEnabled) => {
            return Err(mount_failure(&error, None));
        }
        // NotFound or an unrecognised lookup reply: check the mounted list and
        // then try a normal mount.
        Err(_) => {}
    }
    if let Ok(entries) = mounter.copy_devices().await {
        let mounted = mounted_image_types(&entries);
        if mounted.iter().any(|kind| {
            kind.eq_ignore_ascii_case("Personalized") || kind.eq_ignore_ascii_case("Developer")
        }) {
            return Ok(());
        }
    }

    let developer_mode = match mounter.query_developer_mode_status().await {
        Ok(enabled) => Some(enabled),
        Err(error @ idevice::IdeviceError::DeviceLocked)
        | Err(error @ idevice::IdeviceError::DeveloperModeNotEnabled) => {
            return Err(mount_failure(&error, None));
        }
        Err(_) => None,
    };
    if developer_mode == Some(false) {
        return Err(
            "Developer Mode is OFF. Turn it on in Settings → Privacy & Security → Developer Mode, \
             keep the iPhone unlocked, then try Apply position again."
                .to_string(),
        );
    }

    let chip_id = tunnel
        .rsd
        .properties
        .get("UniqueChipID")
        .and_then(|v| v.as_unsigned_integer())
        .ok_or("the iPhone did not report its chip ID")?;
    let read = |name: &str| {
        std::fs::read(ddi_dir.join(name)).map_err(|error| {
            format!(
                "developer disk image cache is missing or unreadable ({name}): {error}. \
                 Delete Extra Tools' cache (Settings) or reinstall the app, then tap Apply position again."
            )
        })
    };
    mounter
        .mount_personalized_rsd(
            &mut tunnel.adapter,
            &mut tunnel.rsd,
            read("Image.dmg")?,
            read("Image.dmg.trustcache")?,
            &read("BuildManifest.plist")?,
            None,
            chip_id,
        )
        .await
        .map_err(|error| mount_failure(&error, developer_mode))
}

async fn run_location(
    mut tunnel: Tunnel,
    mut commands: mpsc::Receiver<Command>,
    ready: oneshot::Sender<Result<()>>,
) {
    let server = RemoteServerClient::connect_rsd(&mut tunnel.adapter, &mut tunnel.rsd).await;
    let mut server = match server {
        Ok(server) => server,
        Err(error) => {
            let _ = ready.send(Err(format!("developer services: {error}")));
            return;
        }
    };
    if let Err(error) = server.read_message(0).await {
        let _ = ready.send(Err(format!("developer services: {error}")));
        return;
    }
    let mut location = match LocationSimulationClient::new(&mut server).await {
        Ok(location) => location,
        Err(error) => {
            let _ = ready.send(Err(format!("location service: {error}")));
            return;
        }
    };
    let _ = ready.send(Ok(()));

    while let Some(command) = commands.recv().await {
        match command {
            Command::Set(latitude, longitude, done) => {
                let outcome = location.set(latitude, longitude).await.map_err(fail("set location"));
                let _ = done.send(outcome);
            }
            Command::Clear(done) => {
                let _ = done.send(location.clear().await.map_err(fail("clear location")));
                return;
            }
        }
    }
}

async fn send_set(sender: &mpsc::Sender<Command>, latitude: f64, longitude: f64) -> Result<()> {
    let (done, outcome) = oneshot::channel();
    sender
        .send(Command::Set(latitude, longitude, done))
        .await
        .map_err(|_| "the location session ended".to_string())?;
    outcome.await.map_err(|_| "the location session ended".to_string())?
}

pub async fn location_set(request: &Value) -> Result<Value> {
    let latitude = request["latitude"].as_f64().ok_or("missing latitude")?;
    let longitude = request["longitude"].as_f64().ok_or("missing longitude")?;
    let mut session = location_session().lock().await;

    if let Some(sender) = session.as_ref()
        && send_set(sender, latitude, longitude).await.is_ok()
    {
        return Ok(Value::Null);
    }

    let mut tunnel = tunnel(text(request, "host")?, text(request, "pairing_path")?).await?;
    mount_developer_image(&mut tunnel, Path::new(text(request, "ddi_dir")?)).await?;
    let (sender, commands) = mpsc::channel(4);
    let (ready, started) = oneshot::channel();
    // The DVT future is not `Send`, so it gets its own thread on this runtime.
    let runtime = tokio::runtime::Handle::current();
    std::thread::spawn(move || runtime.block_on(run_location(tunnel, commands, ready)));
    started.await.map_err(|_| "developer services closed".to_string())??;
    send_set(&sender, latitude, longitude).await?;
    *session = Some(sender);
    Ok(Value::Null)
}

pub async fn location_clear() -> Result<Value> {
    let Some(sender) = location_session().lock().await.take() else {
        return Err("no simulated location is active".to_string());
    };
    let (done, outcome) = oneshot::channel();
    sender
        .send(Command::Clear(done))
        .await
        .map_err(|_| "the location session ended".to_string())?;
    outcome.await.map_err(|_| "the location session ended".to_string())??;
    Ok(Value::Null)
}

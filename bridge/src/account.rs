//! Apple ID sign-in, developer services, signing and installing.
//!
//! Two slots: "mine" (this iPhone's owner) and "theirs" (Side by Side).

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::OnceLock;

use isideload::anisette::remote_v3::RemoteV3AnisetteProvider;
use isideload::auth::apple_account::{AppleAccount, TwoFactorCallbackParams, TwoFactorCallbackResponse};
use isideload::dev::app_ids::AppIdsApi;
use isideload::dev::certificates::DevelopmentCertificate;
use isideload::dev::developer_session::DeveloperSession;
use isideload::dev::devices::DevicesApi;
use isideload::dev::teams::TeamsApi;
use isideload::sideload::builder::{ExtensionsBehavior, ExtensionsBehaviorSelection, MaxCertsBehavior};
use isideload::sideload::install::install_app_rsd;
use isideload::sideload::{SideloaderBuilder, TeamSelection};
use isideload::util::fs_storage::FsStorage;
use serde_json::{Value, json};
use tokio::sync::Mutex;

use crate::{Events, Result, device, fail, text};

#[derive(Clone)]
struct Account {
    session: DeveloperSession,
    email: String,
    storage_dir: PathBuf,
}

fn accounts() -> &'static Mutex<HashMap<String, Account>> {
    static ACCOUNTS: OnceLock<Mutex<HashMap<String, Account>>> = OnceLock::new();
    ACCOUNTS.get_or_init(Default::default)
}

async fn account(request: &Value) -> Result<Account> {
    accounts()
        .lock()
        .await
        .get(text(request, "slot")?)
        .cloned()
        .ok_or_else(|| "sign in with the Apple ID first".to_string())
}

pub async fn sign_in(request: &Value, events: Events) -> Result<Value> {
    let slot = text(request, "slot")?.to_string();
    let email = text(request, "email")?.to_string();
    let password = text(request, "password")?;
    let storage_dir = PathBuf::from(text(request, "storage_dir")?);
    std::fs::create_dir_all(&storage_dir).map_err(fail("storage folder"))?;

    let anisette = RemoteV3AnisetteProvider::new(
        text(request, "anisette_url")?,
        Box::new(FsStorage::new(storage_dir.clone())),
        "0".to_string(),
    )
    .map_err(fail("anisette"))?;

    let code_events = events.clone();
    let two_factor = move |params: TwoFactorCallbackParams| {
        let events = code_events.clone();
        async move {
            let numbers: Vec<Value> = params
                .numbers
                .iter()
                .map(|n| json!({ "id": n.id, "label": n.number_with_dial_code }))
                .collect();
            let answer = tokio::task::block_in_place(|| {
                events.ask(json!({
                    "event": "2fa",
                    "error": params.last_error,
                    "numbers": numbers,
                }))
            });
            Ok(match answer.split_once(':') {
                Some(("code", code)) => TwoFactorCallbackResponse::SubmitCode(code.to_string()),
                Some(("sms", id)) => match id.parse() {
                    Ok(id) => TwoFactorCallbackResponse::SendSms(id),
                    Err(_) => TwoFactorCallbackResponse::Abort,
                },
                _ => TwoFactorCallbackResponse::Abort,
            })
        }
    };

    let mut apple = AppleAccount::builder(&email)
        .anisette_provider(anisette)
        .login(password, two_factor)
        .await
        .map_err(fail("Apple sign-in"))?;
    let mut session = DeveloperSession::from_account(&mut apple)
        .await
        .map_err(fail("developer services"))?;
    let team = first_team(&mut session).await?;

    accounts().lock().await.insert(
        slot,
        Account { session, email: email.clone(), storage_dir },
    );
    Ok(json!({ "email": email, "team_id": team.team_id }))
}

pub async fn sign_out(request: &Value) -> Result<Value> {
    accounts().lock().await.remove(text(request, "slot")?);
    Ok(Value::Null)
}

async fn first_team(session: &mut DeveloperSession) -> Result<isideload::dev::teams::DeveloperTeam> {
    session
        .list_teams()
        .await
        .map_err(fail("list teams"))?
        .into_iter()
        .next()
        .ok_or_else(|| "this Apple ID has no developer team".to_string())
}

/// Signs `ipa_path` for the paired iPhone, installs it over the tunnel and
/// hands it the pairing file.
pub async fn install(request: &Value, events: Events) -> Result<Value> {
    let account = account(request).await?;
    let ipa = PathBuf::from(text(request, "ipa_path")?);
    let pairing_path = text(request, "pairing_path")?;
    let more_memory = request["increased_memory"].as_bool().unwrap_or(false);

    events.progress("Connecting to the iPhone", 0.02);
    let mut tunnel = device::tunnel(text(request, "host")?, pairing_path).await?;
    let udid = tunnel.property("UniqueDeviceID")?;

    let mut session = account.session.clone();
    let team = first_team(&mut session).await?;
    session
        .ensure_device_registered(&team, "iPhone", &udid, None)
        .await
        .map_err(fail("register the iPhone"))?;

    let certificate_events = events.clone();
    // Never revoke without asking: it breaks apps signed with that certificate.
    let choose_certificates = move |certificates: Vec<DevelopmentCertificate>| {
        let events = certificate_events.clone();
        async move {
            let list: Vec<Value> = certificates
                .iter()
                .filter_map(|c| {
                    c.serial_number.as_ref().map(|serial| {
                        json!({ "serial": serial, "name": c.machine_name.clone().or(c.name.clone()) })
                    })
                })
                .collect();
            let answer = tokio::task::block_in_place(|| {
                events.ask(json!({ "event": "certificates", "certificates": list }))
            });
            let serials: Vec<String> = answer
                .split(',')
                .filter(|s| !s.is_empty())
                .map(str::to_string)
                .collect();
            Ok((!serials.is_empty()).then_some(serials))
        }
    };

    type NoExtensionPrompt = fn(
        &[isideload::sideload::bundle::Bundle],
    ) -> std::future::Ready<std::result::Result<ExtensionsBehavior, rootcause::Report>>;

    let mut sideloader = SideloaderBuilder::<_, NoExtensionPrompt>::new(session, account.email.clone())
        .team_selection(TeamSelection::First)
        .storage(Box::new(FsStorage::new(account.storage_dir.clone())))
        .max_certs_behavior(MaxCertsBehavior::Prompt(choose_certificates))
        .extensions_behavior(ExtensionsBehaviorSelection::Fixed(ExtensionsBehavior::RegisterAll))
        .machine_name("UnifiedSideload".to_string())
        .delete_app_after_install(false)
        .build();

    let sign_events = events.clone();
    let (signed, _) = sideloader
        .sign_app(
            ipa,
            Some(team),
            more_memory,
            Some(move |fraction: f32| {
                sign_events.progress("Signing", f64::from(fraction));
                std::future::ready(())
            }),
            None,
            Some(&udid),
        )
        .await
        .map_err(fail("sign"))?;

    let bundle_id = plist::from_file::<_, plist::Dictionary>(signed.join("Info.plist"))
        .ok()
        .and_then(|info| info.get("CFBundleIdentifier")?.as_string().map(str::to_string))
        .ok_or("the signed app has no bundle identifier")?;
    let embeds_sidestore = signed.join("Frameworks/SideStoreApp.framework").is_dir();

    let install_events = events.clone();
    install_app_rsd(&mut tunnel.adapter, &mut tunnel.rsd, &signed, move |percent| {
        install_events.progress("Installing", percent as f64 / 100.0);
    })
    .await
    .map_err(fail("install"))?;
    let _ = std::fs::remove_dir_all(&signed);

    // SideStore renames this legacy file into the right slot and selects the
    // pairing protocol itself on its next launch.
    let documents = if embeds_sidestore {
        Some("/Documents/SideStore/Documents")
    } else if bundle_id.starts_with("com.SideStore.SideStore") {
        Some("/Documents")
    } else {
        None
    };
    let mut handoff = "not a SideStore build".to_string();
    if let Some(folder) = documents {
        events.progress("Handing over the pairing file", 0.98);
        let bytes = std::fs::read(pairing_path).map_err(fail("read pairing file"))?;
        let path = format!("{folder}/ALTPairingFile.mobiledevicepairing");
        handoff = match device::write_to_app(&mut tunnel, &bundle_id, &path, &bytes).await {
            Ok(()) => "done".to_string(),
            Err(error) => format!("failed: {error}"),
        };
        // The SideStore hooks in the host read this at the next launch.
        let mut settings = plist::Dictionary::new();
        settings.insert("anisetteURL".into(), text(request, "anisette_url")?.into());
        let mut xml = Vec::new();
        plist::to_writer_xml(&mut xml, &settings).map_err(fail("anisette handoff"))?;
        let path = format!("{folder}/ExtraToolsHandoff.plist");
        if embeds_sidestore && let Err(error) = device::write_to_app(&mut tunnel, &bundle_id, &path, &xml).await {
            handoff = format!("{handoff}; anisette server failed: {error}");
        }
    }

    Ok(json!({ "bundle_id": bundle_id, "pairing_handoff": handoff }))
}

/// Turns on Increased Memory Limit for App IDs that already exist. Apple allows
/// this for free accounts. The app gets it at its next re-sign (refresh).
pub async fn enable_memory(request: &Value) -> Result<Value> {
    let mut session = account(request).await?.session;
    let team = first_team(&mut session).await?;
    let known = session
        .list_app_ids(&team, None)
        .await
        .map_err(fail("list App IDs"))?
        .app_ids;

    let mut report = Vec::new();
    for wanted in request["bundle_ids"].as_array().into_iter().flatten().filter_map(Value::as_str) {
        let outcome = match known.iter().find(|id| id.identifier == wanted) {
            None => "no App ID under this Apple ID".to_string(),
            Some(app_id) => match session.add_increased_memory_limit(&team, app_id).await {
                Ok(()) => "enabled".to_string(),
                Err(error) => format!("Apple refused: {error}"),
            },
        };
        report.push(json!({ "bundle_id": wanted, "outcome": outcome }));
    }
    Ok(Value::Array(report))
}

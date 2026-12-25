//! Apple ID sign-in, saved session restore, developer services, entitlements,
//! signing and installing.
//!
//! Two slots: "mine" (this iPhone's owner, saved by Swift in the Keychain) and
//! "theirs" (Side by Side, memory only). The raw password is only used for
//! Apple's SRP sign-in and is never stored anywhere.

use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;

use idevice::RsdService;
use apple_codesign_quick::ProvisioningProfile;
use idevice::misagent::MisagentClient;
use isideload::anisette::{AnisetteClientInfo, AnisetteProvider, remote_v3::RemoteV3AnisetteProvider};
use isideload::auth::apple_account::{AppToken, AppleAccount, TwoFactorCallbackParams, TwoFactorCallbackResponse};
use isideload::dev::app_groups::AppGroupsApi;
use isideload::dev::app_ids::{AppId, AppIdsApi};
use isideload::dev::certificates::{CertificatesApi, DevelopmentCertificate};
use isideload::dev::developer_session::DeveloperSession;
use isideload::dev::device_type::{DeveloperDeviceType, dev_url};
use isideload::dev::devices::DevicesApi;
use isideload::dev::teams::{DeveloperTeam, TeamsApi};
use isideload::sideload::application::Application;
use isideload::sideload::builder::{ExtensionsBehavior, ExtensionsBehaviorSelection, MaxCertsBehavior};
use isideload::sideload::cert_identity::CertificateIdentity;
use isideload::sideload::install::install_app_rsd;
use isideload::sideload::{SideloaderBuilder, TeamSelection};
use isideload::util::fs_storage::FsStorage;
use serde_json::{Value, json};
use tokio::sync::Mutex;

use crate::{Events, Result, custom, device, fail, text};

/// The name this app's development certificate is requested under.
const MACHINE_NAME: &str = "UnifiedSideload";
/// The provisioning profile of the last app signed, kept for export.
const LAST_PROFILE: &str = "last.mobileprovision";
const VPN_KEY: &str = "com.apple.developer.networking.vpn.api";
/// Apple's App ID feature key for Personal VPN.
const VPN_FEATURE: &str = "V66P55NK2I";

/// Asks which certificate to revoke. Never revokes without an answer.
fn certificate_prompt(
    events: Events,
) -> impl Fn(
    Vec<DevelopmentCertificate>,
) -> std::future::Ready<std::result::Result<Option<Vec<String>>, rootcause::Report>>
+ Send
+ Sync {
    move |certificates: Vec<DevelopmentCertificate>| {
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
        std::future::ready(Ok((!serials.is_empty()).then_some(serials)))
    }
}

/// Turns on Personal VPN for the App ID signing is about to use, so the
/// provisioning profile it downloads carries the entitlement.
async fn enable_vpn_before_signing(
    session: &mut DeveloperSession,
    team: &DeveloperTeam,
    ipa: &Path,
) -> Result<()> {
    let app = Application::new(ipa.to_path_buf()).map_err(fail("read the app"))?;
    let original = app.main_bundle_id().map_err(fail("read the app"))?;
    let name = app.main_app_name().map_err(fail("read the app"))?;
    let identifier = format!("{original}.{}", team.team_id);
    let existing = session
        .list_app_ids(team, None)
        .await
        .map_err(fail("list App IDs"))?
        .app_ids
        .into_iter()
        .find(|id| id.identifier == identifier);
    let mut app_id = match existing {
        Some(app_id) => app_id,
        None => session
            .add_app_id(team, &name, &identifier, None)
            .await
            .map_err(fail("register the App ID"))?,
    };
    enable_feature(session, team, &mut app_id, VPN_FEATURE).await
}

#[derive(Clone)]
struct Account {
    session: DeveloperSession,
    email: String,
    storage_dir: PathBuf,
    team: DeveloperTeam,
    team_name: String,
    team_free: bool,
}

#[derive(Clone)]
struct TeamInfo {
    team_id: String,
    name: String,
    is_free: bool,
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

// Anisette v3 server order from BariStore's MIT-licensed engine: macOS-library
// servers first, then the Windows-library ones. Apple refuses servers on its
// Android ADI library (-80046), so those are skipped.
const ANISETTE_SERVERS: &[&str] = &[
    "https://new.ani.sidestore.io",
    "https://mac-ani.jkcoxson.com",
    "https://ani.iloader.app",
    "https://ani3.stikstore.app",
    "https://ani2.iloader.app",
    "https://ani.jkcoxson.com",
    "https://ani2.stikstore.app",
    "https://win.ani.sidestore.io",
];

/// The current Mac identity that SideStore and SideInstaller report. Apple
/// answers a client info with `<macOS;` with HTTP 503, so use `<Mac OS X;`.
fn current_mac_info() -> AnisetteClientInfo {
    AnisetteClientInfo {
        client_info: "<MacBookPro18,3> <Mac OS X;26.6;25F84> <com.apple.AuthKit/1 (com.apple.akd/1.0)>"
            .to_string(),
        user_agent: "AuthKit/1 (Macintosh; OS X 26.6) (com.apple.akd/1.0)".to_string(),
    }
}

fn android_adi(info: &AnisetteClientInfo) -> bool {
    let client = info.client_info.trim();
    client.contains("<Android;")
        || client.starts_with("<MacBookPro13,2> <macOS;13.1;22C65>")
        || client.starts_with("<MacBookPro15,1> <Mac OS X;10.15.2;19C57>")
}

fn old_mac_client(info: &AnisetteClientInfo) -> bool {
    info.client_info.contains("<macOS;")
}

fn candidate_servers(requested: &str) -> Vec<String> {
    let requested = requested.trim().trim_end_matches('/');
    let mut servers = Vec::new();
    if requested.starts_with("https://") || requested.starts_with("http://") {
        servers.push(requested.to_string());
    }
    for server in ANISETTE_SERVERS {
        if !servers.iter().any(|item| item == server) {
            servers.push((*server).to_string());
        }
    }
    servers
}

fn provider(
    server: &str,
    storage_dir: &PathBuf,
    info: Option<AnisetteClientInfo>,
) -> Result<RemoteV3AnisetteProvider> {
    std::fs::create_dir_all(storage_dir).map_err(fail("storage folder"))?;
    let provider = RemoteV3AnisetteProvider::new(
        server,
        Box::new(FsStorage::new(storage_dir.clone())),
        "0".to_string(),
    )
    .map_err(fail("anisette"))?
    .set_client_info_override(info);
    Ok(provider)
}

/// An anisette identity is provisioned under the server and client info it is
/// used with. Drop the old state when either changes so provisioning and
/// GrandSlam login agree (prevents -29004 and -45061).
fn mark_anisette_identity(storage_dir: &PathBuf, server: &str, info: &AnisetteClientInfo) {
    let fingerprint = format!("{server}\n{}\n{}\n", info.client_info, info.user_agent);
    let marker = storage_dir.join("ani_client_info");
    let previous = std::fs::read_to_string(&marker).unwrap_or_default();
    if previous != fingerprint {
        let _ = std::fs::remove_file(storage_dir.join("ani_state"));
        let _ = std::fs::write(&marker, fingerprint);
    }
}

async fn advertised_info(server: &str, storage_dir: &PathBuf) -> Result<AnisetteClientInfo> {
    let provider = provider(server, storage_dir, None)?;
    provider
        .get_client_info()
        .await
        .map_err(fail("anisette client info"))
}

fn clear_anisette_files(storage_dir: &PathBuf) {
    for name in ["ani_state", "ani_client_info", "anisette-route"] {
        let _ = std::fs::remove_file(storage_dir.join(name));
    }
}

fn save_route(storage_dir: &PathBuf, server: &str, current_mac: bool) {
    let claim = if current_mac { "current-mac" } else { "advertised" };
    let _ = std::fs::write(
        storage_dir.join("anisette-route"),
        format!("{server}\n{claim}\n"),
    );
}

fn saved_route(storage_dir: &PathBuf) -> Option<(String, bool)> {
    let text = std::fs::read_to_string(storage_dir.join("anisette-route")).ok()?;
    let mut lines = text.lines();
    let server = lines.next()?.trim().to_string();
    if server.is_empty() {
        return None;
    }
    let claim = lines.next().unwrap_or("advertised").trim();
    Some((server, claim == "current-mac"))
}

fn refused_client_or_identity(error: &str) -> bool {
    error.contains("503")
        || error.contains("-80045")
        || error.contains("-80046")
        || error.contains("-23782")
        || error.contains("-22410")
}

fn identity_needs_reset(error: &str) -> bool {
    let lower = error.to_lowercase();
    error.contains("-45061")
        || error.contains("-29004")
        || error.contains("(-2)")
        || lower.contains("not provisioned")
        || lower.contains("incorrectlyprovisioned")
}

fn wrong_password(error: &str) -> bool {
    error.contains("-20101") || error.contains("-20970") || error.contains("-22406")
}

fn provider_for_claim(
    server: &str,
    storage_dir: &PathBuf,
    advertised: &AnisetteClientInfo,
    use_current_mac: bool,
) -> Result<(RemoteV3AnisetteProvider, AnisetteClientInfo)> {
    let force_current = use_current_mac || old_mac_client(advertised);
    let info = if force_current {
        current_mac_info()
    } else {
        advertised.clone()
    };
    mark_anisette_identity(storage_dir, server, &info);
    let provider = provider(
        server,
        storage_dir,
        if force_current { Some(info.clone()) } else { None },
    )?;
    Ok((provider, info))
}

async fn login_attempt(
    provider: RemoteV3AnisetteProvider,
    email: &str,
    password: &str,
    events: Events,
) -> Result<(AppleAccount, AppToken, String)> {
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

    let mut apple = AppleAccount::builder(email)
        .anisette_provider(provider)
        .login(password, two_factor)
        .await
        .map_err(fail("Apple sign-in"))?;
    let token = apple
        .get_app_token("xcode.auth")
        .await
        .map_err(fail("get the developer session token"))?;
    let adsid = apple
        .spd
        .as_ref()
        .and_then(|spd| spd.get("adsid"))
        .and_then(|value| value.as_string())
        .map(str::to_string)
        .ok_or_else(|| "Apple sign-in did not return an account identifier".to_string())?;
    Ok((apple, token, adsid))
}

async fn first_team(session: &mut DeveloperSession) -> Result<DeveloperTeam> {
    session
        .list_teams()
        .await
        .map_err(fail("list teams"))?
        .into_iter()
        .next()
        .ok_or_else(|| "this Apple ID has no developer team".to_string())
}

fn fallback_team_free(team: &DeveloperTeam) -> bool {
    team.r#type
        .as_deref()
        .map(|kind| {
            let lower = kind.to_lowercase();
            lower == "free" || lower == "individual"
        })
        .unwrap_or(false)
}

/// Reads listTeams directly so free teams are recognised the same way SideSign
/// does: an Individual team with one "free" membership is a free Apple ID.
async fn team_info(session: &mut DeveloperSession, fallback: &DeveloperTeam) -> TeamInfo {
    let mut info = TeamInfo {
        team_id: fallback.team_id.clone(),
        name: fallback.name.clone().unwrap_or_default(),
        is_free: fallback_team_free(fallback),
    };

    let Ok(response) = session
        .send_dev_request_no_response(&dev_url("listTeams", DeveloperDeviceType::Any), None)
        .await
    else {
        return info;
    };
    let Some(entries) = response.get("teams").and_then(|value| value.as_array()) else {
        return info;
    };
    let Some(entry) = entries
        .iter()
        .filter_map(|value| value.as_dictionary())
        .find(|team| {
            team.get("teamId").and_then(|value| value.as_string()) == Some(fallback.team_id.as_str())
        })
    else {
        return info;
    };

    if let Some(name) = entry.get("name").and_then(|value| value.as_string()) {
        info.name = name.to_string();
    }
    let kind = entry
        .get("type")
        .and_then(|value| value.as_string())
        .unwrap_or("");
    let memberships: Vec<String> = entry
        .get("memberships")
        .and_then(|value| value.as_array())
        .map(|list| {
            list.iter()
                .filter_map(|value| value.as_dictionary())
                .filter_map(|membership| membership.get("name").and_then(|v| v.as_string()))
                .map(str::to_string)
                .collect()
        })
        .unwrap_or_default();
    let has_free_membership = memberships.len() == 1
        && memberships[0].to_lowercase().contains("free");
    info.is_free = kind.eq_ignore_ascii_case("free")
        || (kind.eq_ignore_ascii_case("Individual") && has_free_membership)
        || (!kind.eq_ignore_ascii_case("Company/Organization")
            && !kind.eq_ignore_ascii_case("Organization")
            && has_free_membership);
    info
}

pub async fn sign_in(request: &Value, events: Events) -> Result<Value> {
    let slot = text(request, "slot")?.to_string();
    let email = text(request, "email")?.to_string();
    let password = text(request, "password")?;
    let storage_dir = PathBuf::from(text(request, "storage_dir")?);
    let requested = request["anisette_url"].as_str().unwrap_or("");
    let servers = candidate_servers(requested);
    let saved = saved_route(&storage_dir);
    let mut last_error = "Apple sign-in failed".to_string();
    let mut signed_in = None;

    // Sign-in rotates between the advertised client info and the current Mac
    // claim, and across anisette servers, when Apple refuses the client or
    // identity (HTTP 503, -80045/-80046/-23782/-22410). Credential errors stop
    // at once so repeated attempts do not risk an account lock.
    'servers: for server in servers {
        let advertised = match advertised_info(&server, &storage_dir).await {
            Ok(info) => {
                if android_adi(&info) {
                    last_error = format!(
                        "The anisette server {server} runs Apple's Android ADI library; \
                         Apple refuses that (-80046). Choose another server in Settings."
                    );
                    continue;
                }
                info
            }
            Err(error) => {
                last_error = error;
                continue;
            }
        };

        let mut claims = Vec::new();
        if let Some((saved_server, saved_claim)) = &saved
            && saved_server == &server
        {
            claims.push(*saved_claim);
        }
        for claim in [false, true] {
            if !claims.contains(&claim) {
                claims.push(claim);
            }
        }

        for use_current_mac in claims {
            // Never send the old `<macOS;` spelling that Apple now answers 503.
            if old_mac_client(&advertised) && !use_current_mac {
                continue;
            }
            let (provider, _info) =
                match provider_for_claim(&server, &storage_dir, &advertised, use_current_mac) {
                    Ok(value) => value,
                    Err(error) => {
                        last_error = error;
                        continue;
                    }
                };
            match login_attempt(provider, &email, password, events.clone()).await {
                Ok(result) => {
                    save_route(&storage_dir, &server, use_current_mac);
                    signed_in = Some(result);
                    break 'servers;
                }
                Err(error) => {
                    let lower = error.to_lowercase();
                    if wrong_password(&error)
                        || lower.contains("cancel")
                        || lower.contains("abort")
                    {
                        return Err(error);
                    }
                    if identity_needs_reset(&error) {
                        // Drop the stale identity once and provision a fresh one
                        // on the same server and claim.
                        clear_anisette_files(&storage_dir);
                        if let Ok((provider, _)) =
                            provider_for_claim(&server, &storage_dir, &advertised, use_current_mac)
                            && let Ok(result) =
                                login_attempt(provider, &email, password, events.clone()).await
                        {
                            save_route(&storage_dir, &server, use_current_mac);
                            signed_in = Some(result);
                            break 'servers;
                        }
                        last_error = error;
                        continue;
                    }
                    if refused_client_or_identity(&error) {
                        last_error = error;
                        continue;
                    }
                    return Err(error);
                }
            }
        }
    }

    let Some((apple, token, adsid)) = signed_in else {
        return Err(last_error);
    };

    let mut session = DeveloperSession::new(
        token.clone(),
        adsid.clone(),
        apple.grandslam_client.clone(),
        apple.anisette_generator.clone(),
    );
    let team = first_team(&mut session).await?;
    let info = team_info(&mut session, &team).await;

    accounts().lock().await.insert(
        slot,
        Account {
            session,
            email: email.clone(),
            storage_dir,
            team,
            team_name: info.name.clone(),
            team_free: info.is_free,
        },
    );

    Ok(json!({
        "email": email,
        "team_id": info.team_id,
        "team_name": info.name,
        "is_free": info.is_free,
        "session": {
            "adsid": adsid,
            "token": token.token,
            "duration": token.duration,
            "expiry": token.expiry,
        }
    }))
}

/// Rebuilds the developer session from a token saved in the iOS Keychain.
/// No password is needed or accepted here. Reuses the server and client-info
/// claim that issued the token when that route is saved.
pub async fn restore_session(request: &Value) -> Result<Value> {
    let slot = text(request, "slot")?.to_string();
    let email = text(request, "email")?.to_string();
    let adsid = text(request, "adsid")?.to_string();
    let token = text(request, "token")?.to_string();
    let duration = request["duration"].as_u64().unwrap_or(0);
    let expiry = request["expiry"].as_u64().unwrap_or(0);
    let storage_dir = PathBuf::from(text(request, "storage_dir")?);
    let requested = request["anisette_url"].as_str().unwrap_or("");
    let route = saved_route(&storage_dir).or_else(|| {
        candidate_servers(requested)
            .into_iter()
            .next()
            .map(|server| (server, false))
    });
    let Some((server, use_current_mac)) = route else {
        return Err("no anisette server is configured".to_string());
    };
    let advertised = advertised_info(&server, &storage_dir)
        .await
        .unwrap_or_else(|_| current_mac_info());
    let (provider, _) =
        provider_for_claim(&server, &storage_dir, &advertised, use_current_mac)?;

    let apple = AppleAccount::builder(&email)
        .anisette_provider(provider)
        .build()
        .await
        .map_err(fail("restore Apple session"))?;
    let mut session = DeveloperSession::new(
        AppToken {
            token,
            duration,
            expiry,
        },
        adsid,
        apple.grandslam_client.clone(),
        apple.anisette_generator.clone(),
    );

    let team = first_team(&mut session)
        .await
        .map_err(|error| format!("{error}. The saved session could not be checked."))?;
    let info = team_info(&mut session, &team).await;
    save_route(&storage_dir, &server, use_current_mac);
    accounts().lock().await.insert(
        slot,
        Account {
            session,
            email: email.clone(),
            storage_dir,
            team,
            team_name: info.name.clone(),
            team_free: info.is_free,
        },
    );

    Ok(json!({
        "email": email,
        "team_id": info.team_id,
        "team_name": info.name,
        "is_free": info.is_free,
    }))
}

pub async fn sign_out(request: &Value) -> Result<Value> {
    accounts().lock().await.remove(text(request, "slot")?);
    Ok(Value::Null)
}

/// Manual "Reset Anisette State": removes the saved anisette identity and
/// route, so the next sign-in provisions a fresh identity.
pub async fn reset_anisette(request: &Value) -> Result<Value> {
    let storage_dir = PathBuf::from(text(request, "storage_dir")?);
    clear_anisette_files(&storage_dir);
    Ok(json!({ "cleared": true }))
}

/// Quick profile refresh: downloads a fresh provisioning profile for the
/// existing App ID (same certificate) and installs it through misagent, so the
/// app's expiry is extended without signing or uploading the IPA again.
pub async fn refresh_profile(request: &Value) -> Result<Value> {
    let account = account(request).await?;
    let bundle_id = text(request, "bundle_id")?;
    let mut session = account.session.clone();
    let team = account.team.clone();
    let suffix = format!(".{}", team.team_id);
    let identifier = if bundle_id.ends_with(&suffix) {
        bundle_id.to_string()
    } else {
        format!("{bundle_id}{suffix}")
    };
    let known = session
        .list_app_ids(&team, None)
        .await
        .map_err(fail("list App IDs"))?
        .app_ids;
    let app_id = known
        .into_iter()
        .find(|id| id.identifier == identifier)
        .ok_or_else(|| {
            format!("No App ID {identifier} under this Apple ID. Sign and install the app once first.")
        })?;
    let profile = session
        .download_team_provisioning_profile(&team, &app_id, None)
        .await
        .map_err(fail("download provisioning profile"))?;
    let slice: &[u8] = profile.encoded_profile.as_ref();
    let bytes = slice.to_vec();
    let mut tunnel = device::tunnel(text(request, "host")?, text(request, "pairing_path")?).await?;
    let mut misagent = MisagentClient::connect_rsd(&mut tunnel.adapter, &mut tunnel.rsd)
        .await
        .map_err(fail("profile service"))?;
    misagent
        .install(bytes.clone())
        .await
        .map_err(fail("install provisioning profile"))?;
    Ok(json!({
        "bundle_id": bundle_id,
        "app_id": identifier,
        "profile_bytes": bytes.len(),
        "expires": format!("{:?}", profile.date_expire),
    }))
}

/// Writes this Apple ID's development certificate as a `.p12`. It reuses the
/// matching certificate Apple already lists and only requests one when there
/// is none, which avoids error 7460 on free accounts.
pub async fn export_certificate(request: &Value, events: Events) -> Result<Value> {
    let account = account(request).await?;
    let out = text(request, "out_path")?;
    let password = request["password"].as_str().unwrap_or("");
    let mut session = account.session.clone();
    let team = account.team.clone();
    // If Apple's list cannot be read, stop here: the library would otherwise
    // go on to request a new certificate.
    session
        .list_ios_certs(&team)
        .await
        .map_err(fail("list certificates"))?;
    let storage = FsStorage::new(account.storage_dir.clone());
    let identity = CertificateIdentity::retrieve(
        MACHINE_NAME,
        &account.email,
        &mut session,
        &team,
        &storage,
        &MaxCertsBehavior::Prompt(certificate_prompt(events)),
    )
    .await
    .map_err(fail("certificate"))?;
    let p12 = custom::compatible_p12(&identity, password)?;
    std::fs::write(out, p12).map_err(fail("write the .p12"))?;

    // The last profile is only "matching" if it names this certificate.
    let mut profile_written = false;
    if let Some(profile_out) = request["profile_out_path"].as_str()
        && let Ok(bytes) = std::fs::read(account.storage_dir.join(LAST_PROFILE))
        && let Ok(profile) = ProvisioningProfile::parse(&bytes)
        && !custom::profile_expired(&profile)
        && let Ok(der) = x509_cert::der::Encode::to_der(&identity.certificate)
        && custom::profile_has_certificate(&profile, &der)
    {
        std::fs::write(profile_out, bytes).map_err(fail("write the .mobileprovision"))?;
        profile_written = true;
    }
    Ok(json!({ "serial": identity.get_serial_number(), "profile": profile_written }))
}

/// Refreshes the provisioning profile of every installed app, and of its
/// extensions, that has an App ID under this Apple ID.
pub async fn refresh_all(request: &Value) -> Result<Value> {
    let account = account(request).await?;
    let installed: Vec<String> = device::apps(request)
        .await?
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|app| app["bundle_id"].as_str().map(str::to_string))
        .collect();
    let mut session = account.session.clone();
    let team = account.team.clone();
    let targets: Vec<AppId> = session
        .list_app_ids(&team, None)
        .await
        .map_err(fail("list App IDs"))?
        .app_ids
        .into_iter()
        .filter(|id| {
            installed.iter().any(|bundle| {
                id.identifier == *bundle || id.identifier.starts_with(&format!("{bundle}."))
            })
        })
        .collect();
    if targets.is_empty() {
        return Err("no installed app belongs to this Apple ID, so there is nothing to refresh".to_string());
    }

    let mut tunnel = device::tunnel(text(request, "host")?, text(request, "pairing_path")?).await?;
    let mut misagent = MisagentClient::connect_rsd(&mut tunnel.adapter, &mut tunnel.rsd)
        .await
        .map_err(fail("profile service"))?;
    let mut refreshed = Vec::new();
    let mut failed = Vec::new();
    for app_id in &targets {
        let outcome: Result<()> = async {
            let profile = session
                .download_team_provisioning_profile(&team, app_id, None)
                .await
                .map_err(fail("download provisioning profile"))?;
            let slice: &[u8] = profile.encoded_profile.as_ref();
            misagent
                .install(slice.to_vec())
                .await
                .map_err(fail("install provisioning profile"))?;
            Ok(())
        }
        .await;
        match outcome {
            Ok(()) => refreshed.push(app_id.identifier.clone()),
            Err(error) => failed.push(json!({ "bundle_id": app_id.identifier, "error": error })),
        }
    }
    Ok(json!({ "refreshed": refreshed, "failed": failed }))
}

/// Signs `ipa_path` for the paired iPhone, installs it over the tunnel and
/// hands it the pairing file. `entitlement_report` lists which requested
/// entitlements ended up in the signature.
pub async fn install(request: &Value, events: Events) -> Result<Value> {
    let account = account(request).await?;
    let ipa = PathBuf::from(text(request, "ipa_path")?);
    let pairing_path = text(request, "pairing_path")?;
    let requested: Vec<String> = request["entitlements"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .map(str::to_string)
        .collect();
    let more_memory = request["increased_memory"].as_bool().unwrap_or(false)
        || requested
            .iter()
            .any(|key| key == "com.apple.developer.kernel.increased-memory-limit");

    events.progress("Connecting to the iPhone", 0.02);
    let mut tunnel = device::tunnel(text(request, "host")?, pairing_path).await?;
    let udid = tunnel.property("UniqueDeviceID")?;

    let mut session = account.session.clone();
    let team = account.team.clone();
    session
        .ensure_device_registered(&team, "iPhone", &udid, None)
        .await
        .map_err(fail("register the iPhone"))?;

    let mut vpn_refusal = None;
    if requested.iter().any(|key| key == VPN_KEY) {
        events.progress("Requesting Personal VPN", 0.05);
        if let Err(error) = enable_vpn_before_signing(&mut session, &team, &ipa).await {
            vpn_refusal = Some(error);
        }
    }

    // Never revoke without asking: it breaks apps signed with that certificate.
    let choose_certificates = certificate_prompt(events.clone());

    type NoExtensionPrompt = fn(
        &[isideload::sideload::bundle::Bundle],
    ) -> std::future::Ready<std::result::Result<ExtensionsBehavior, rootcause::Report>>;

    let mut sideloader = SideloaderBuilder::<_, NoExtensionPrompt>::new(session, account.email.clone())
        .team_selection(TeamSelection::First)
        .storage(Box::new(FsStorage::new(account.storage_dir.clone())))
        .max_certs_behavior(MaxCertsBehavior::Prompt(choose_certificates))
        .extensions_behavior(ExtensionsBehaviorSelection::Fixed(ExtensionsBehavior::RegisterAll))
        .machine_name(MACHINE_NAME.to_string())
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
        .map_err(|error| {
            if account.team_free {
                format!(
                    "sign: {error}\n\
                     Apple refused this signing or entitlement for this Apple ID. Extra Tools \
                     attempted every selected entitlement; turn off the one named in this message \
                     on the Entitlements page and try again."
                )
            } else {
                format!("sign: {error}")
            }
        })?;

    let bundle_id = plist::from_file::<_, plist::Dictionary>(signed.join("Info.plist"))
        .ok()
        .and_then(|info| info.get("CFBundleIdentifier")?.as_string().map(str::to_string))
        .ok_or("the signed app has no bundle identifier")?;
    let embeds_sidestore = signed.join("Frameworks/SideStoreApp.framework").is_dir();
    let entitlements = custom::signed_entitlements(&signed)?;
    let (accepted, unsupported) = custom::entitlement_report(&requested, &entitlements, |key| {
        match (&vpn_refusal, key) {
            (Some(error), VPN_KEY) => format!("Apple refused Personal VPN: {error}"),
            _ => "Apple did not include it in the provisioning profile".to_string(),
        }
    });
    let _ = std::fs::copy(
        signed.join("embedded.mobileprovision"),
        account.storage_dir.join(LAST_PROFILE),
    );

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

    Ok(json!({
        "bundle_id": bundle_id,
        "pairing_handoff": handoff,
        "entitlement_report": {
            "accepted": accepted,
            "unsupported": unsupported,
            "note": "Accepted keys were read back from the signed app."
        }
    }))
}

/// Turns on Increased Memory Limit for App IDs that already exist. Apple allows
/// this for free accounts. The app gets it at its next re-sign (refresh).
pub async fn enable_memory(request: &Value) -> Result<Value> {
    let account = account(request).await?;
    let mut session = account.session.clone();
    let team = account.team.clone();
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

async fn enable_feature(
    session: &mut DeveloperSession,
    team: &DeveloperTeam,
    app_id: &mut AppId,
    feature: &str,
) -> Result<()> {
    let mut body = plist::Dictionary::new();
    body.insert(feature.into(), plist::Value::Boolean(true));
    let updated = session
        .update_app_id(team, app_id, body, None)
        .await
        .map_err(fail("update App ID capability"))?;
    *app_id = updated;
    Ok(())
}

async fn apply_key(
    session: &mut DeveloperSession,
    team: &DeveloperTeam,
    app_id: &mut AppId,
    bundle_id: &str,
    key: &str,
) -> Result<String> {
    match key {
        "com.apple.security.application-groups" => {
            let group_identifier = format!("group.{bundle_id}.{}", team.team_id);
            let has_feature = app_id
                .features
                .get("APG3427HIY")
                .and_then(|value| value.as_boolean())
                .unwrap_or(false);
            if !has_feature {
                enable_feature(session, team, app_id, "APG3427HIY")
                    .await
                    .map_err(fail("enable App Groups on the App ID"))?;
            }
            let group_name = if app_id.name.is_empty() {
                bundle_id.to_string()
            } else {
                app_id.name.clone()
            };
            let group = session
                .ensure_app_group(team, &group_name, &group_identifier, None)
                .await
                .map_err(fail("register the App Group"))?;
            session
                .assign_app_group(team, &group, app_id, None)
                .await
                .map_err(fail("assign the App Group"))?;
            Ok(format!("assigned App Group {group_identifier}"))
        }
        "com.apple.developer.kernel.increased-memory-limit" => {
            session
                .add_increased_memory_limit(team, app_id)
                .await
                .map_err(fail("enable Increased Memory Limit"))?;
            Ok("enabled Increased Memory Limit on the App ID; refresh or re-sign the app".to_string())
        }
        "com.apple.developer.kernel.increased-debugging-memory-limit" => {
            enable_feature(session, team, app_id, "increasedDebuggingMemoryLimit").await?;
            Ok("enabled Increased Debugging Memory Limit on the App ID".to_string())
        }
        "com.apple.developer.kernel.extended-virtual-addressing" => {
            enable_feature(session, team, app_id, "extendedVirtualAddressing").await?;
            Ok("enabled Extended Virtual Addressing on the App ID".to_string())
        }
        "inter-app-audio" => {
            enable_feature(session, team, app_id, "IAD53UNK2F").await?;
            Ok("enabled Inter-App Audio on the App ID".to_string())
        }
        "get-task-allow" => Ok(
            "included by the development provisioning profile when the app is signed".to_string(),
        ),
        VPN_KEY => {
            enable_feature(session, team, app_id, VPN_FEATURE).await?;
            Ok("enabled Personal VPN on the App ID. It is not in the app until you sign and install it again".to_string())
        }
        "com.apple.developer.game-center" | "game-center" => {
            enable_feature(session, team, app_id, "gameCenter").await?;
            Ok("enabled Game Center on the App ID".to_string())
        }
        "com.apple.developer.healthkit" => {
            enable_feature(session, team, app_id, "healthKit").await?;
            Ok("enabled HealthKit on the App ID".to_string())
        }
        "com.apple.developer.homekit" => {
            enable_feature(session, team, app_id, "homeKit").await?;
            Ok("enabled HomeKit on the App ID".to_string())
        }
        "com.apple.developer.networking.multipath" => {
            enable_feature(session, team, app_id, "multipath").await?;
            Ok("enabled Multipath Networking on the App ID".to_string())
        }
        "com.apple.developer.networking.wifi-info" => {
            enable_feature(session, team, app_id, "accessWiFiInformation").await?;
            Ok("enabled Wi-Fi Info on the App ID".to_string())
        }
        _ => Err(format!(
            "{key} needs Apple's developer portal capability settings; \
             it is kept in the saved .entitlements file for signing"
        )),
    }
}

/// Applies chosen entitlements to existing App IDs. Every selected key is
/// attempted and Apple's answer is reported per app and key.
pub async fn apply_entitlements(request: &Value) -> Result<Value> {
    let account = account(request).await?;
    let mut session = account.session.clone();
    let team = account.team.clone();
    let keys: Vec<String> = request["keys"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .map(str::to_string)
        .collect();
    let bundle_ids: Vec<String> = request["bundle_ids"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .map(str::to_string)
        .collect();
    if keys.is_empty() {
        return Err("turn on at least one capability first".to_string());
    }
    if bundle_ids.is_empty() {
        return Err("select at least one app first".to_string());
    }

    let known = session
        .list_app_ids(&team, None)
        .await
        .map_err(fail("list App IDs"))?
        .app_ids;
    let mut outcomes = Vec::new();
    for bundle_id in &bundle_ids {
        let Some(mut app_id) = known.iter().find(|id| id.identifier == *bundle_id).cloned() else {
            outcomes.push(json!({
                "bundle_id": bundle_id,
                "key": "*",
                "status": "skipped",
                "detail": "No App ID for this app under the signed-in Apple ID yet. Install or refresh it once, then apply."
            }));
            continue;
        };
        for key in &keys {
            match apply_key(&mut session, &team, &mut app_id, bundle_id, key).await {
                Ok(detail) => outcomes.push(json!({
                    "bundle_id": bundle_id,
                    "key": key,
                    // Turning on a capability does not change a signed app.
                    "status": if key == VPN_KEY { "enabled, not yet signed" } else { "applied" },
                    "detail": detail
                })),
                Err(error) => outcomes.push(json!({
                    "bundle_id": bundle_id,
                    "key": key,
                    "status": "failed",
                    "detail": if account.team_free {
                        format!("Apple refused this capability: {error}")
                    } else {
                        error
                    }
                })),
            }
        }
    }
    Ok(Value::Array(outcomes))
}

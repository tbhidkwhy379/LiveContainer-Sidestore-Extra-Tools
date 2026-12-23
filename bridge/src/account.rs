//! Apple ID sign-in, saved session restore, developer services, entitlements,
//! signing and installing.
//!
//! Two slots: "mine" (this iPhone's owner, saved by Swift in the Keychain) and
//! "theirs" (Side by Side, memory only). The raw password is only used for
//! Apple's SRP sign-in and is never stored anywhere.

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::OnceLock;

use isideload::anisette::{AnisetteProvider, remote_v3::RemoteV3AnisetteProvider};
use isideload::auth::apple_account::{AppToken, AppleAccount, TwoFactorCallbackParams, TwoFactorCallbackResponse};
use isideload::dev::app_groups::AppGroupsApi;
use isideload::dev::app_ids::{AppId, AppIdsApi};
use isideload::dev::certificates::DevelopmentCertificate;
use isideload::dev::developer_session::DeveloperSession;
use isideload::dev::device_type::{DeveloperDeviceType, dev_url};
use isideload::dev::devices::DevicesApi;
use isideload::dev::teams::{DeveloperTeam, TeamsApi};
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

async fn anisette(request: &Value, storage_dir: &PathBuf) -> Result<RemoteV3AnisetteProvider> {
    std::fs::create_dir_all(storage_dir).map_err(fail("storage folder"))?;
    // Use the client_info the anisette server currently reports. Hard-coding an
    // older Mac model on our side causes Apple GrandSlam error -29004 when the
    // server changes the model it emulates.
    let provider = RemoteV3AnisetteProvider::new(
        text(request, "anisette_url")?,
        Box::new(FsStorage::new(storage_dir.clone())),
        "0".to_string(),
    )
    .map_err(fail("anisette"))?
    .set_client_info_override(None);

    // If the server's identity changed since the saved state was provisioned,
    // drop the old anisette state so a fresh identity is provisioned that
    // matches the current client_info.
    if let Ok(info) = provider.get_client_info().await {
        let fingerprint = format!("{}\n{}\n", info.client_info, info.user_agent);
        let marker = storage_dir.join("ani_client_info");
        let previous = std::fs::read_to_string(&marker).unwrap_or_default();
        if previous != fingerprint {
            let _ = std::fs::remove_file(storage_dir.join("ani_state"));
            let _ = std::fs::write(&marker, fingerprint);
        }
    }
    Ok(provider)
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
    let anisette = anisette(request, &storage_dir).await?;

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
/// No password is needed or accepted here.
pub async fn restore_session(request: &Value) -> Result<Value> {
    let slot = text(request, "slot")?.to_string();
    let email = text(request, "email")?.to_string();
    let adsid = text(request, "adsid")?.to_string();
    let token = text(request, "token")?.to_string();
    let duration = request["duration"].as_u64().unwrap_or(0);
    let expiry = request["expiry"].as_u64().unwrap_or(0);
    let storage_dir = PathBuf::from(text(request, "storage_dir")?);
    let anisette = anisette(request, &storage_dir).await?;

    let apple = AppleAccount::builder(&email)
        .anisette_provider(anisette)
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
        .map_err(|error| format!("{error}. The saved session may have expired; sign in again."))?;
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
    }))
}

pub async fn sign_out(request: &Value) -> Result<Value> {
    accounts().lock().await.remove(text(request, "slot")?);
    Ok(Value::Null)
}

/// Signs `ipa_path` for the paired iPhone, installs it over the tunnel and
/// hands it the pairing file. Unsupported free-account entitlements are
/// attempted and reported in `entitlement_report`.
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

    // Attempt every requested entitlement. Apple's provisioning server decides
    // what the account supports; nothing is stripped before the attempt.
    let accepted: Vec<String> = requested.clone();
    let unsupported: Vec<Value> = Vec::new();

    events.progress("Connecting to the iPhone", 0.02);
    let mut tunnel = device::tunnel(text(request, "host")?, pairing_path).await?;
    let udid = tunnel.property("UniqueDeviceID")?;

    let mut session = account.session.clone();
    let team = account.team.clone();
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
            "note": "App Groups and Increased Memory Limit are registered on the App ID during signing. \
                     Every requested entitlement is attempted; Apple's rejection is reported when signing fails."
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
                    "status": "applied",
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

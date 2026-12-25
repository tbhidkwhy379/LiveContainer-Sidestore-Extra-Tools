//! Signing with the user's own `.p12` and `.mobileprovision`, with no Apple ID.
//!
//! The certificate password is used to open the `.p12` in memory and is never
//! written by this module. Nothing here talks to Apple's developer services.

use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use apple_codesign_quick::{
    BundleSigningSettings, ProvisioningProfile, RustCryptoCmsSigner, sign_bundle,
};
use isideload::sideload::application::Application;
use isideload::sideload::cert_identity::CertificateIdentity;
use isideload::sideload::install::install_app_rsd;
use p12_keystore::{
    EncryptionAlgorithm, KeyStore, KeyStoreEntry, MacAlgorithm, Pkcs12ImportPolicy, PrivateKey,
    PrivateKeyChain,
};
use plist::{Dictionary, Value as Plist};
use rsa::RsaPrivateKey;
use rsa::pkcs8::{DecodePrivateKey, EncodePrivateKey};
use serde_json::{Value, json};
use x509_cert::Certificate;
use x509_cert::der::{Decode, Encode};

use crate::{Events, Result, device, fail, text};

struct Material {
    identity: CertificateIdentity,
    profile: ProvisioningProfile,
    profile_bytes: Vec<u8>,
}

/// A `.p12` that Apple's `SecPKCS12Import` can open. The library's default
/// (AES-256 with SHA-256) is refused by older iOS, and LiveContainer reads the
/// certificate with that API.
pub fn compatible_p12(identity: &CertificateIdentity, password: &str) -> Result<Vec<u8>> {
    let certificate = identity
        .certificate
        .to_der()
        .map_err(fail("encode the certificate"))?;
    let key = identity
        .private_key
        .to_pkcs8_der()
        .map_err(fail("encode the key"))?;
    let chain = PrivateKeyChain::new(
        identity.get_serial_number().into_bytes(),
        PrivateKey::from_der(key.as_bytes()).map_err(fail("encode the key"))?,
        vec![
            p12_keystore::Certificate::from_der(&certificate)
                .map_err(fail("encode the certificate"))?,
        ],
    );
    let mut store = KeyStore::new();
    store.add_entry("extratools", KeyStoreEntry::PrivateKeyChain(chain));
    store
        .writer(password)
        .encryption_algorithm(EncryptionAlgorithm::PbeWithShaAnd3KeyTripleDesCbc)
        .mac_algorithm(MacAlgorithm::HmacSha1)
        .write()
        .map_err(fail("write the .p12"))
}

/// True when the profile was issued for this certificate.
pub fn profile_has_certificate(profile: &ProvisioningProfile, certificate_der: &[u8]) -> bool {
    profile
        .plist()
        .get("DeveloperCertificates")
        .and_then(Plist::as_array)
        .is_some_and(|list| list.iter().any(|item| item.as_data() == Some(certificate_der)))
}

pub fn profile_expired(profile: &ProvisioningProfile) -> bool {
    profile
        .plist()
        .get("ExpirationDate")
        .and_then(Plist::as_date)
        .is_some_and(|date| SystemTime::from(date) <= SystemTime::now())
}

fn profile_covers(profile: &ProvisioningProfile, udid: &str) -> bool {
    let plist = profile.plist();
    if plist
        .get("ProvisionsAllDevices")
        .and_then(Plist::as_boolean)
        .unwrap_or(false)
    {
        return true;
    }
    plist
        .get("ProvisionedDevices")
        .and_then(Plist::as_array)
        .is_some_and(|list| {
            list.iter()
                .filter_map(Plist::as_string)
                .any(|device| device.eq_ignore_ascii_case(udid))
        })
}

/// `application-identifier` split into its prefix and bundle id pattern.
fn app_identifier(profile: &ProvisioningProfile) -> Result<(String, String)> {
    profile
        .entitlements()
        .get("application-identifier")
        .and_then(Plist::as_string)
        .and_then(|value| value.split_once('.'))
        .map(|(prefix, pattern)| (prefix.to_string(), pattern.to_string()))
        .ok_or_else(|| "the provisioning profile has no application identifier".to_string())
}

fn load(p12_path: &str, password: &str, profile_path: &str) -> Result<Material> {
    let p12 = std::fs::read(p12_path).map_err(fail("read the .p12"))?;
    let store = KeyStore::from_pkcs12(&p12, password, Pkcs12ImportPolicy::Strict)
        .map_err(|error| format!("could not open the .p12 (check the password): {error}"))?;
    let (_, chain) = store
        .private_key_chain()
        .ok_or("the .p12 holds no private key with a certificate")?;
    let private_key = RsaPrivateKey::from_pkcs8_der(chain.key().as_der())
        .map_err(|error| format!("the .p12 key is not a usable RSA key: {error}"))?;
    let leaf = chain
        .certs()
        .first()
        .ok_or("the .p12 holds no certificate")?;
    let certificate =
        Certificate::from_der(leaf.as_der()).map_err(fail("read the certificate"))?;

    if certificate
        .tbs_certificate
        .validity
        .not_after
        .to_system_time()
        <= SystemTime::now()
    {
        return Err("the certificate has expired".to_string());
    }

    let profile_bytes = std::fs::read(profile_path).map_err(fail("read the .mobileprovision"))?;
    let profile =
        ProvisioningProfile::parse(&profile_bytes).map_err(fail("read the .mobileprovision"))?;
    if profile_expired(&profile) {
        return Err("the provisioning profile has expired".to_string());
    }
    let der = certificate.to_der().map_err(fail("encode the certificate"))?;
    if !profile_has_certificate(&profile, &der) {
        return Err("the provisioning profile was not issued for this certificate".to_string());
    }

    Ok(Material {
        identity: CertificateIdentity {
            machine_id: String::new(),
            machine_name: String::new(),
            private_key,
            certificate,
        },
        profile,
        profile_bytes,
    })
}

/// Reads the entitlements out of the signed main executable's code signature,
/// so a report only claims what was really signed in.
pub fn signed_entitlements(app: &Path) -> Result<Dictionary> {
    const MAGIC: [u8; 4] = [0xfa, 0xde, 0x71, 0x71];
    let info: Dictionary =
        plist::from_file(app.join("Info.plist")).map_err(fail("read the signed Info.plist"))?;
    let executable = info
        .get("CFBundleExecutable")
        .and_then(Plist::as_string)
        .ok_or("the signed app names no executable")?;
    let data = std::fs::read(app.join(executable)).map_err(fail("read the signed executable"))?;

    for (start, window) in data.windows(4).enumerate() {
        if window != MAGIC {
            continue;
        }
        let Some(length) = data
            .get(start + 4..start + 8)
            .and_then(|bytes| bytes.try_into().ok())
            .map(|bytes| u32::from_be_bytes(bytes) as usize)
        else {
            continue;
        };
        let Some(xml) = data.get(start + 8..start.saturating_add(length)) else {
            continue;
        };
        if let Ok(entitlements) = plist::from_bytes::<Dictionary>(xml) {
            return Ok(entitlements);
        }
    }
    Err("the signed app carries no entitlements".to_string())
}

/// Splits the requested keys into those present in the signature and those not.
pub fn entitlement_report(
    requested: &[String],
    signed: &Dictionary,
    reason: impl Fn(&str) -> String,
) -> (Vec<String>, Vec<Value>) {
    let mut accepted = Vec::new();
    let mut unsupported = Vec::new();
    for key in requested {
        let present = match signed.get(key) {
            Some(Plist::Boolean(value)) => *value,
            Some(_) => true,
            None => false,
        };
        if present {
            accepted.push(key.clone());
        } else {
            unsupported.push(json!({ "key": key, "reason": reason(key) }));
        }
    }
    (accepted, unsupported)
}

fn resolve_bundle_id(pattern: &str, original: &str, has_extensions: bool) -> Result<String> {
    if pattern == "*" {
        return Ok(original.to_string());
    }
    if let Some(prefix) = pattern.strip_suffix('*') {
        return if original.starts_with(prefix) {
            Ok(original.to_string())
        } else {
            Err(format!(
                "the provisioning profile covers {pattern}, not {original}"
            ))
        };
    }
    if pattern != original && has_extensions {
        return Err(format!(
            "the provisioning profile covers only {pattern}, but this app has extensions. \
             Use a wildcard profile."
        ));
    }
    Ok(pattern.to_string())
}

/// Signs `ipa` in a temporary folder and returns the signed `.app` and its
/// bundle id.
fn sign(ipa: PathBuf, material: &Material) -> Result<(PathBuf, String)> {
    let (prefix, pattern) = app_identifier(&material.profile)?;
    let mut app = Application::new(ipa).map_err(fail("read the app"))?;
    let original = app.main_bundle_id().map_err(fail("read the app"))?;
    let bundle_id = resolve_bundle_id(&pattern, &original, !app.bundle.app_extensions().is_empty())?;
    if bundle_id != original {
        app.update_bundle_id(&original, &bundle_id)
            .map_err(fail("rename the app"))?;
    }
    app.bundle.write_info().map_err(fail("write Info.plist"))?;
    for extension in app.bundle.app_extensions_mut() {
        extension.write_info().map_err(fail("write Info.plist"))?;
    }

    let chain = material
        .identity
        .profile_to_certificate_chain(&material.profile)
        .map_err(fail("certificate chain"))?;
    let signer = RustCryptoCmsSigner::new(
        material.identity.private_key.clone(),
        material.identity.certificate.clone(),
        chain,
    );
    let entitlements_for = |id: &str| {
        let mut entitlements = material.profile.entitlements().clone();
        entitlements.insert(
            "application-identifier".to_string(),
            Plist::String(format!("{prefix}.{id}")),
        );
        entitlements
    };
    let team = material.profile.team_id();
    let profile = material.profile_bytes.as_slice();
    let root = app.bundle.bundle_dir.clone();

    let mut settings = BundleSigningSettings::new(team, entitlements_for(&bundle_id), Some(&signer));
    settings.embedded_mobileprovision = Some(profile);
    for extension in app.bundle.app_extensions() {
        let Some(id) = extension.bundle_identifier() else {
            continue;
        };
        // ExtensionKit extensions are not reached by the recursive signer.
        if extension
            .bundle_dir
            .parent()
            .is_some_and(|folder| folder.ends_with("Extensions"))
        {
            let mut own = BundleSigningSettings::new(team, entitlements_for(id), Some(&signer));
            own.embedded_mobileprovision = Some(profile);
            sign_bundle(&extension.bundle_dir, &own).map_err(fail("sign an extension"))?;
        } else {
            settings
                .entitlements_by_bundle_id
                .insert(id.to_string(), entitlements_for(id));
            settings
                .embedded_mobileprovisions_by_bundle_id
                .insert(id.to_string(), profile);
        }
    }
    sign_bundle(&root, &settings).map_err(fail("sign"))?;
    Ok((root, bundle_id))
}

/// Opens both files and checks that they belong together.
pub async fn check(request: &Value) -> Result<Value> {
    let material = load(
        text(request, "p12_path")?,
        request["password"].as_str().unwrap_or(""),
        text(request, "profile_path")?,
    )?;
    let (_, pattern) = app_identifier(&material.profile)?;
    let expires = material
        .profile
        .plist()
        .get("ExpirationDate")
        .and_then(Plist::as_date)
        .and_then(|date| SystemTime::from(date).duration_since(UNIX_EPOCH).ok())
        .map(|duration| duration.as_secs());
    Ok(json!({
        "team_id": material.profile.team_id(),
        "app_id": pattern,
        "expires": expires,
    }))
}

/// Signs with the custom certificate and installs over the tunnel.
pub async fn install(request: &Value, events: Events) -> Result<Value> {
    let material = load(
        text(request, "p12_path")?,
        request["password"].as_str().unwrap_or(""),
        text(request, "profile_path")?,
    )?;
    let ipa = PathBuf::from(text(request, "ipa_path")?);
    let requested: Vec<String> = request["entitlements"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .map(str::to_string)
        .collect();

    events.progress("Connecting to the iPhone", 0.02);
    let mut tunnel = device::tunnel(text(request, "host")?, text(request, "pairing_path")?).await?;
    let udid = tunnel.property("UniqueDeviceID")?;
    if !profile_covers(&material.profile, &udid) {
        return Err("the provisioning profile does not include this iPhone".to_string());
    }

    events.progress("Signing", 0.2);
    let (signed, bundle_id) = sign(ipa, &material)?;
    let entitlements = signed_entitlements(&signed)?;
    let (accepted, unsupported) = entitlement_report(&requested, &entitlements, |_| {
        "the provisioning profile does not grant it".to_string()
    });

    let install_events = events.clone();
    install_app_rsd(&mut tunnel.adapter, &mut tunnel.rsd, &signed, move |percent| {
        install_events.progress("Installing", percent as f64 / 100.0);
    })
    .await
    .map_err(fail("install"))?;
    let _ = std::fs::remove_dir_all(&signed);

    Ok(json!({
        "bundle_id": bundle_id,
        "entitlement_report": { "accepted": accepted, "unsupported": unsupported },
    }))
}

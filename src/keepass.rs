//! Client du protocole navigateur de KeePassXC : une connexion par action, rien entre deux.
//!
//! Prise Unix locale, messages JSON chiffrés (boîte NaCl). Les mots de passe restent dans
//! KeePassXC ; Petrel ne garde que la clé publique qui l'identifie auprès de chaque base.

use std::fs::{self, OpenOptions};
use std::io::{self, Read, Write};
use std::os::unix::fs::OpenOptionsExt;
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::time::Duration;
use std::{env, fmt};

use crypto_box::aead::{Aead, AeadCore, OsRng};
use crypto_box::{PublicKey, SalsaBox, SecretKey};

use crate::json::{self, Value};

/// KeePassXC ne répond qu'une fois sa fenêtre d'autorisation fermée.
const PATIENCE: Duration = Duration::from_secs(120);
/// Au-delà, la réponse n'est pas celle qu'on attend.
const MAX_REPLY: usize = 1 << 20;

#[derive(Debug, PartialEq)]
pub struct Login {
    pub name: String,
    pub login: String,
    pub password: String,
    pub uuid: String,
}

#[derive(Debug, PartialEq)]
pub enum Error {
    /// KeePassXC fermé, ou intégration aux navigateurs désactivée.
    Unreachable,
    Locked,
    /// L'association a été refusée ou annulée dans KeePassXC.
    Denied,
    /// Autre code d'erreur rendu par KeePassXC.
    Code(u32),
    Failed(&'static str),
}

impl fmt::Display for Error {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Unreachable => {
                f.write_str("Ouvre KeePassXC (intégration aux navigateurs activée)")
            }
            Self::Locked => f.write_str("Déverrouille KeePassXC, puis recommence"),
            Self::Denied => f.write_str("Autorisation refusée dans KeePassXC"),
            Self::Code(code) => write!(f, "KeePassXC : erreur {code}"),
            Self::Failed(what) => f.write_str(what),
        }
    }
}

/// La prise de KeePassXC ; les builds de débogage acceptent `PETREL_KPXC_SOCKET`.
pub fn default_socket() -> PathBuf {
    if cfg!(debug_assertions)
        && let Some(path) = env::var_os("PETREL_KPXC_SOCKET")
    {
        return path.into();
    }
    env::temp_dir().join("org.keepassxc.KeePassXC.BrowserServer")
}

#[derive(Debug, PartialEq)]
pub enum Saved {
    Added,
    Updated,
}

/// Identifiants connus pour `url` ; vide s'il n'y en a aucun.
///
/// Au premier usage d'une base, KeePassXC demande d'autoriser Petrel.
pub fn logins(socket: &Path, keys: &Path, url: &str) -> Result<Vec<Login>, Error> {
    Session::open(socket, keys)?.logins(url)
}

/// Ajoute l'identifiant, ou met à jour celui qui porte le même nom pour ce site.
pub fn save(
    socket: &Path,
    keys: &Path,
    url: &str,
    login: &str,
    password: &str,
) -> Result<Saved, Error> {
    let mut session = Session::open(socket, keys)?;
    let uuid = session
        .logins(url)?
        .into_iter()
        .find(|known| known.login == login)
        .map(|known| known.uuid);
    let mut fields = vec![
        ("url", url),
        ("submitUrl", url),
        ("id", session.association.id.as_str()),
        ("login", login),
        ("password", password),
    ];
    if let Some(uuid) = &uuid {
        fields.push(("uuid", uuid));
    }
    let reply = session.link.call("set-login", &object(&fields), None)?;
    if reply.get("error").and_then(Value::str) == Some("error") {
        return Err(Error::Failed("KeePassXC n'a pas enregistré"));
    }
    Ok(if uuid.is_some() {
        Saved::Updated
    } else {
        Saved::Added
    })
}

/// Clé qui identifie Petrel auprès d'une base. KeePassXC n'en vérifie que la partie publique.
struct Association {
    id: String,
    key: String,
}

/// Une connexion chiffrée et associée à la base ouverte.
struct Session {
    link: Link,
    association: Association,
}

impl Session {
    fn open(socket: &Path, keys: &Path) -> Result<Self, Error> {
        let mut link = Link::connect(socket)?;
        let hash = link
            .call("get-databasehash", &object(&[]), Some("true"))?
            .get("hash")
            .and_then(Value::str)
            .ok_or(Error::Failed("base sans empreinte"))?
            .to_owned();

        if let Some(known) = stored(keys, &hash) {
            let fields = [("id", known.id.as_str()), ("key", known.key.as_str())];
            match link.call("test-associate", &object(&fields), None) {
                Ok(_) => {
                    return Ok(Self {
                        link,
                        association: known,
                    });
                }
                // La clé a été retirée dans KeePassXC : on redemande.
                Err(Error::Code(NOT_ASSOCIATED)) => {}
                Err(error) => return Err(error),
            }
        }

        let key = base64(SecretKey::generate(&mut OsRng).public_key().as_bytes());
        let client = link.public_key.clone();
        let reply = link.call(
            "associate",
            &object(&[("key", &client), ("idKey", &key)]),
            None,
        )?;
        let id = reply
            .get("id")
            .and_then(Value::str)
            .ok_or(Error::Failed("association sans nom"))?
            .to_owned();
        let association = Association { id, key };
        store(keys, &hash, &association)
            .map_err(|_| Error::Failed("clé d'association non enregistrée"))?;
        Ok(Self { link, association })
    }

    fn logins(&mut self, url: &str) -> Result<Vec<Login>, Error> {
        let Association { id, key } = &self.association;
        // Seul champ non textuel du protocole : la liste des clés.
        let message = format!(
            r#"{{"action":"get-logins","url":{url},"submitUrl":{url},"id":{id},"keys":[{{"id":{id},"key":{key}}}]}}"#,
            url = json::quote(url),
            id = json::quote(id),
            key = json::quote(key),
        );
        let reply = match self.link.send("get-logins", &message, None) {
            Err(Error::Code(NO_LOGINS)) => return Ok(Vec::new()),
            reply => reply?,
        };
        let Some(Value::Array(entries)) = reply.get("entries") else {
            return Ok(Vec::new());
        };
        let text = |entry: &Value, key: &str| {
            entry
                .get(key)
                .and_then(Value::str)
                .unwrap_or_default()
                .to_owned()
        };
        Ok(entries
            .iter()
            .map(|entry| Login {
                name: text(entry, "name"),
                login: text(entry, "login"),
                password: text(entry, "password"),
                uuid: text(entry, "uuid"),
            })
            .collect())
    }
}

/// Codes d'erreur de KeePassXC (`BrowserMessageBuilder.h`) que le client traite à part.
const NOT_ASSOCIATED: u32 = 8;
const NO_LOGINS: u32 = 15;

fn refusal(code: &str) -> Error {
    match code.parse() {
        Ok(1) => Error::Locked,
        Ok(6) => Error::Denied,
        Ok(code) => Error::Code(code),
        Err(_) => Error::Failed("erreur sans code"),
    }
}

/// Objet JSON à valeurs textuelles, sans son champ `action`.
fn object(fields: &[(&str, &str)]) -> String {
    fields
        .iter()
        .map(|(key, value)| format!(",{}:{}", json::quote(key), json::quote(value)))
        .collect()
}

/// Le canal chiffré avec KeePassXC.
struct Link {
    stream: UnixStream,
    cipher: SalsaBox,
    client_id: String,
    public_key: String,
    pending: Vec<u8>,
}

impl Link {
    fn connect(socket: &Path) -> Result<Self, Error> {
        let mut stream = UnixStream::connect(socket).map_err(|_| Error::Unreachable)?;
        stream
            .set_read_timeout(Some(PATIENCE))
            .map_err(|_| Error::Unreachable)?;
        let secret = SecretKey::generate(&mut OsRng);
        let public_key = base64(secret.public_key().as_bytes());
        let client_id = base64(&SalsaBox::generate_nonce(&mut OsRng));
        let nonce: [u8; 24] = SalsaBox::generate_nonce(&mut OsRng).into();

        // Seul échange en clair : les clés publiques de la session.
        let request = format!(
            r#"{{"action":"change-public-keys","publicKey":"{public_key}","nonce":"{}","clientID":"{client_id}"}}"#,
            base64(&nonce)
        );
        let mut pending = Vec::new();
        write(&mut stream, &request)?;
        let reply = read_reply(&mut stream, &mut pending, "change-public-keys")?;
        check_nonce(&reply, &increment(nonce))?;
        let host: [u8; 32] = reply
            .get("publicKey")
            .and_then(Value::str)
            .and_then(unbase64)
            .and_then(|bytes| bytes.try_into().ok())
            .ok_or(Error::Failed("clé de KeePassXC illisible"))?;
        Ok(Self {
            stream,
            cipher: SalsaBox::new(&PublicKey::from(host), &secret),
            client_id,
            public_key,
            pending,
        })
    }

    /// Action dont tous les champs sont du texte (`fields` vient de [`object`]).
    fn call(&mut self, action: &str, fields: &str, unlock: Option<&str>) -> Result<Value, Error> {
        let message = format!(r#"{{"action":{}{fields}}}"#, json::quote(action));
        self.send(action, &message, unlock)
    }

    /// Chiffre `message`, l'envoie et rend la réponse déchiffrée.
    fn send(&mut self, action: &str, message: &str, unlock: Option<&str>) -> Result<Value, Error> {
        let nonce: [u8; 24] = SalsaBox::generate_nonce(&mut OsRng).into();
        let sealed = seal(&self.cipher, &nonce, message.as_bytes())
            .ok_or(Error::Failed("chiffrement impossible"))?;
        let unlock = unlock
            .map(|value| format!(r#","triggerUnlock":"{value}""#))
            .unwrap_or_default();
        let request = format!(
            r#"{{"action":"{action}","message":"{}","nonce":"{}","clientID":"{}"{unlock}}}"#,
            base64(&sealed),
            base64(&nonce),
            self.client_id,
        );
        write(&mut self.stream, &request)?;
        let reply = read_reply(&mut self.stream, &mut self.pending, action)?;

        let expected = increment(nonce);
        check_nonce(&reply, &expected)?;
        let plain = reply
            .get("message")
            .and_then(Value::str)
            .and_then(unbase64)
            .and_then(|sealed| open(&self.cipher, &expected, &sealed))
            .ok_or(Error::Failed("réponse indéchiffrable"))?;
        let inner = std::str::from_utf8(&plain)
            .ok()
            .and_then(json::parse)
            .ok_or(Error::Failed("réponse illisible"))?;
        check_nonce(&inner, &expected)?;
        if inner.get("success").and_then(Value::str) != Some("true") {
            return Err(Error::Failed("KeePassXC a répondu sans succès"));
        }
        Ok(inner)
    }
}

fn write(stream: &mut UnixStream, request: &str) -> Result<(), Error> {
    stream
        .write_all(request.as_bytes())
        .map_err(|_| Error::Unreachable)
}

/// Prochaine réponse à `action`. Les signaux spontanés (base verrouillée…) sont ignorés.
fn read_reply(
    stream: &mut UnixStream,
    pending: &mut Vec<u8>,
    action: &str,
) -> Result<Value, Error> {
    let mut chunk = [0; 4096];
    loop {
        let valid = match std::str::from_utf8(pending) {
            Ok(text) => text,
            Err(error) => std::str::from_utf8(&pending[..error.valid_up_to()]).unwrap_or_default(),
        };
        if let Some((value, used)) = json::parse_first(valid) {
            pending.drain(..used);
            if value.get("action").and_then(Value::str) != Some(action) {
                continue;
            }
            return match value.get("errorCode").and_then(Value::str) {
                Some(code) => Err(refusal(code)),
                None => Ok(value),
            };
        }
        match stream.read(&mut chunk) {
            Ok(read) if read > 0 && pending.len() + read <= MAX_REPLY => {
                pending.extend_from_slice(&chunk[..read]);
            }
            _ => return Err(Error::Failed("KeePassXC n'a pas répondu")),
        }
    }
}

/// Une réponse doit porter le nonce de la requête augmenté d'un : sinon ce n'est pas la sienne.
fn check_nonce(reply: &Value, expected: &[u8; 24]) -> Result<(), Error> {
    if reply.get("nonce").and_then(Value::str) == Some(&base64(expected)) {
        Ok(())
    } else {
        Err(Error::Failed("réponse inattendue"))
    }
}

/// Clés connues : une ligne `empreinte de base <tab> nom <tab> clé` par base.
fn stored(path: &Path, hash: &str) -> Option<Association> {
    let text = fs::read_to_string(path).ok()?;
    text.lines().find_map(|line| {
        let mut parts = line.split('\t');
        (parts.next()? == hash).then_some(())?;
        Some(Association {
            id: parts.next()?.to_owned(),
            key: parts.next()?.to_owned(),
        })
    })
}

fn store(path: &Path, hash: &str, association: &Association) -> io::Result<()> {
    // Un nom contenant une tabulation casserait le fichier : la clé sera redemandée.
    if [hash, &association.id]
        .iter()
        .any(|field| field.contains(['\t', '\n', '\r']))
    {
        return Ok(());
    }
    let old = fs::read_to_string(path).unwrap_or_default();
    let mut text: String = old
        .lines()
        .filter(|line| line.split('\t').next() != Some(hash))
        .map(|line| format!("{line}\n"))
        .collect();
    text.push_str(&format!(
        "{hash}\t{}\t{}\n",
        association.id, association.key
    ));
    if let Some(dir) = path.parent() {
        fs::create_dir_all(dir)?;
    }
    let tmp = path.with_extension("tmp");
    let mut file = OpenOptions::new()
        .write(true)
        .create(true)
        .truncate(true)
        .mode(0o600)
        .open(&tmp)?;
    file.write_all(text.as_bytes())?;
    fs::rename(tmp, path)
}

/// `crypto_box_easy` de libsodium : sceau puis texte chiffré.
fn seal(cipher: &SalsaBox, nonce: &[u8; 24], plain: &[u8]) -> Option<Vec<u8>> {
    cipher.encrypt(nonce.into(), plain).ok()
}

fn open(cipher: &SalsaBox, nonce: &[u8; 24], sealed: &[u8]) -> Option<Vec<u8>> {
    cipher.decrypt(nonce.into(), sealed).ok()
}

/// `sodium_increment` : +1 sur un entier petit-boutiste.
fn increment(mut nonce: [u8; 24]) -> [u8; 24] {
    for byte in &mut nonce {
        *byte = byte.wrapping_add(1);
        if *byte != 0 {
            break;
        }
    }
    nonce
}

const ALPHABET: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

fn base64(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let mut group = [0; 4];
        group[1..=chunk.len()].copy_from_slice(chunk);
        let bits = u32::from_be_bytes(group);
        for i in 0..4 {
            out.push(if i <= chunk.len() {
                char::from(ALPHABET[(bits >> (18 - 6 * i)) as usize & 63])
            } else {
                '='
            });
        }
    }
    out
}

fn unbase64(text: &str) -> Option<Vec<u8>> {
    if !text.len().is_multiple_of(4) {
        return None;
    }
    let body = text.trim_end_matches('=');
    if text.len() - body.len() > 2 {
        return None;
    }
    let mut out = Vec::with_capacity(body.len() * 3 / 4);
    let (mut bits, mut held) = (0u32, 0);
    for byte in body.bytes() {
        let value = ALPHABET.iter().position(|&c| c == byte)?;
        bits = bits << 6 | value as u32;
        held += 6;
        if held >= 8 {
            held -= 8;
            out.push((bits >> held) as u8);
        }
    }
    Some(out)
}

#[cfg(test)]
#[path = "keepass_tests.rs"]
mod tests;

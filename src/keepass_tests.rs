//! Tests du client, face à un faux KeePassXC qui suit le protocole sur une vraie prise Unix.

use std::io::{Read, Write};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::{fs, thread};

use crypto_box::aead::OsRng;

use super::*;
use crate::json::{self, Value};

/// Ce que le faux KeePassXC contient et observe.
#[derive(Default)]
struct Vault {
    hash: String,
    /// (base, identifiant d'association, clé publique)
    associations: Vec<(String, String, String)>,
    /// (url, identifiant, mot de passe, uuid)
    entries: Vec<(String, String, String, String)>,
    locked: bool,
    refuse: bool,
    wrong_nonce: bool,
    actions: Vec<String>,
    unlock_requested: bool,
}

struct Fake {
    dir: PathBuf,
    vault: Arc<Mutex<Vault>>,
}

impl Fake {
    fn start(name: &str) -> Self {
        // Court : le chemin d'une prise Unix est limité à 104 octets.
        let dir = std::env::temp_dir().join(format!("pk-{}-{name}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        let vault = Arc::new(Mutex::new(Vault {
            hash: "base-1".into(),
            ..Vault::default()
        }));
        let listener = UnixListener::bind(dir.join("s")).unwrap();
        serve(listener, Arc::clone(&vault));
        Self { dir, vault }
    }

    fn socket(&self) -> PathBuf {
        self.dir.join("s")
    }

    fn keys(&self) -> PathBuf {
        self.dir.join("data/keepass.tsv")
    }

    fn logins(&self, url: &str) -> Result<Vec<Login>, Error> {
        logins(&self.socket(), &self.keys(), url)
    }

    fn save(&self, url: &str, login: &str, password: &str) -> Result<Saved, Error> {
        save(&self.socket(), &self.keys(), url, login, password)
    }

    fn add(&self, url: &str, login: &str, password: &str, uuid: &str) {
        self.vault.lock().unwrap().entries.push((
            url.into(),
            login.into(),
            password.into(),
            uuid.into(),
        ));
    }

    fn count(&self, action: &str) -> usize {
        let vault = self.vault.lock().unwrap();
        vault.actions.iter().filter(|a| *a == action).count()
    }
}

impl Drop for Fake {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.dir);
    }
}

fn serve(listener: UnixListener, vault: Arc<Mutex<Vault>>) {
    thread::spawn(move || {
        for stream in listener.incoming().flatten() {
            let vault = Arc::clone(&vault);
            thread::spawn(move || connection(stream, &vault));
        }
    });
}

fn connection(mut stream: UnixStream, vault: &Mutex<Vault>) {
    let secret = SecretKey::generate(&mut OsRng);
    let mut cipher: Option<SalsaBox> = None;
    let mut client_key = String::new();
    let mut associated = false;
    let mut buffer = [0; 65536];
    loop {
        let read = match stream.read(&mut buffer) {
            Ok(0) | Err(_) => return,
            Ok(read) => read,
        };
        let text = std::str::from_utf8(&buffer[..read]).unwrap();
        // KeePassXC découpe sur « } » : une requête ne doit en contenir qu'une, à la fin.
        assert_eq!(text.matches('}').count(), 1, "{text}");
        let request = json::parse(text).unwrap();
        let field = |key: &str| {
            request
                .get(key)
                .and_then(Value::str)
                .unwrap_or("")
                .to_owned()
        };
        let action = field("action");
        let nonce: [u8; 24] = unbase64(&field("nonce")).unwrap().try_into().unwrap();
        let mut vault = vault.lock().unwrap();
        vault.actions.push(action.clone());
        let next = if vault.wrong_nonce {
            nonce
        } else {
            increment(nonce)
        };

        if action == "change-public-keys" {
            client_key = field("publicKey");
            let bytes: [u8; 32] = unbase64(&client_key).unwrap().try_into().unwrap();
            cipher = Some(SalsaBox::new(&PublicKey::from(bytes), &secret));
            let reply = format!(
                r#"{{"action":"change-public-keys","version":"2.8.0","publicKey":"{}","success":"true","nonce":"{}"}}"#,
                base64(secret.public_key().as_bytes()),
                base64(&next),
            );
            stream.write_all(reply.as_bytes()).unwrap();
            continue;
        }

        let error = |code: u32| {
            format!(r#"{{"action":"{action}","errorCode":"{code}","error":"erreur {code}"}}"#)
        };
        if vault.locked {
            vault.unlock_requested |= field("triggerUnlock") == "true";
            stream.write_all(error(1).as_bytes()).unwrap();
            continue;
        }
        let cipher = cipher.as_ref().unwrap();
        let plain = open(cipher, &nonce, &unbase64(&field("message")).unwrap()).unwrap();
        let inner = json::parse(std::str::from_utf8(&plain).unwrap()).unwrap();
        let inner_field = |key: &str| inner.get(key).and_then(Value::str).unwrap_or("").to_owned();
        assert_eq!(inner_field("action"), action);
        let hash = vault.hash.clone();

        let body: Result<String, u32> = match action.as_str() {
            "get-databasehash" => Ok(String::new()),
            "associate" => {
                if vault.refuse {
                    Err(6)
                } else {
                    assert_eq!(inner_field("key"), client_key);
                    let id = format!("Petrel \"{}\"", vault.associations.len() + 1);
                    vault
                        .associations
                        .push((hash.clone(), id.clone(), inner_field("idKey")));
                    associated = true;
                    Ok(format!(r#","id":{}"#, json::quote(&id)))
                }
            }
            "test-associate" => {
                let known = vault.associations.iter().any(|(h, id, key)| {
                    *h == hash && *id == inner_field("id") && *key == inner_field("key")
                });
                associated |= known;
                if known { Ok(String::new()) } else { Err(8) }
            }
            "get-logins" if associated => {
                // Page d'essai « lente » : le temps d'en changer avant la réponse.
                if inner_field("url").ends_with("/lent.html") {
                    thread::sleep(std::time::Duration::from_secs(3));
                }
                let entries: Vec<String> = vault
                    .entries
                    .iter()
                    .filter(|e| e.0 == inner_field("url"))
                    .map(|(_, login, password, uuid)| {
                        format!(
                            r#"{{"name":"Fiche","login":{},"password":{},"uuid":"{uuid}"}}"#,
                            json::quote(login),
                            json::quote(password),
                        )
                    })
                    .collect();
                if entries.is_empty() {
                    Err(15)
                } else {
                    Ok(format!(r#","entries":[{}]"#, entries.join(",")))
                }
            }
            "set-login" if associated => {
                let (url, login, password) = (
                    inner_field("url"),
                    inner_field("login"),
                    inner_field("password"),
                );
                let uuid = inner_field("uuid");
                if uuid.is_empty() {
                    let uuid = format!("uuid-{}", vault.entries.len() + 1);
                    vault.entries.push((url, login, password, uuid));
                } else {
                    let entry = vault.entries.iter_mut().find(|e| e.3 == uuid).unwrap();
                    entry.2 = password;
                }
                Ok(r#","error":"success""#.to_owned())
            }
            _ => Err(8),
        };
        let reply = match body {
            Err(code) => error(code),
            Ok(extra) => {
                let plain = format!(
                    r#"{{"success":"true","version":"2.8.0","hash":"{hash}","nonce":"{}"{extra}}}"#,
                    base64(&next)
                );
                let sealed = seal(cipher, &next, plain.as_bytes()).unwrap();
                format!(
                    r#"{{"action":"{action}","message":"{}","nonce":"{}"}}"#,
                    base64(&sealed),
                    base64(&next)
                )
            }
        };
        // Un signal spontané collé devant, puis la réponse en deux morceaux.
        let (head, tail) = reply.split_at(reply.len() / 2);
        let signal = r#"{"action":"database-unlocked"}"#;
        stream
            .write_all(format!("{signal}{head}").as_bytes())
            .unwrap();
        stream.flush().unwrap();
        thread::yield_now();
        stream.write_all(tail.as_bytes()).unwrap();
    }
}

const SITE: &str = "https://exemple.test/connexion";

#[test]
fn first_use_asks_keepassxc_and_keeps_the_key_private() {
    let fake = Fake::start("first");
    fake.add(SITE, "ada", "s\"e}c{r\\et é", "u1");

    let found = fake.logins(SITE).unwrap();

    assert_eq!(
        found,
        [Login {
            name: "Fiche".into(),
            login: "ada".into(),
            password: "s\"e}c{r\\et é".into(),
            uuid: "u1".into(),
        }]
    );
    assert_eq!(fake.count("associate"), 1);
    let mode = fs::metadata(fake.keys()).unwrap().permissions().mode();
    assert_eq!(mode & 0o777, 0o600);
}

#[test]
fn a_known_database_is_not_asked_twice() {
    let fake = Fake::start("twice");
    fake.add(SITE, "ada", "x", "u1");
    fake.logins(SITE).unwrap();
    fake.logins(SITE).unwrap();
    assert_eq!(fake.count("associate"), 1);
    assert_eq!(fake.count("test-associate"), 1);
}

#[test]
fn a_key_removed_in_keepassxc_is_asked_again() {
    let fake = Fake::start("removed");
    fake.logins(SITE).unwrap();
    fake.vault.lock().unwrap().associations.clear();
    fake.logins(SITE).unwrap();
    assert_eq!(fake.count("associate"), 2);
}

#[test]
fn each_database_keeps_its_own_key() {
    let fake = Fake::start("bases");
    fake.logins(SITE).unwrap();
    fake.vault.lock().unwrap().hash = "base-2".into();
    fake.logins(SITE).unwrap();
    fake.vault.lock().unwrap().hash = "base-1".into();
    fake.logins(SITE).unwrap();
    assert_eq!(fake.count("associate"), 2);
}

#[test]
fn a_site_without_entry_gives_an_empty_list() {
    let fake = Fake::start("empty");
    assert_eq!(fake.logins(SITE), Ok(vec![]));
}

#[test]
fn a_locked_database_asks_keepassxc_to_unlock() {
    let fake = Fake::start("locked");
    fake.vault.lock().unwrap().locked = true;
    assert_eq!(fake.logins(SITE), Err(Error::Locked));
    assert!(fake.vault.lock().unwrap().unlock_requested);
}

#[test]
fn a_refusal_in_keepassxc_stores_nothing() {
    let fake = Fake::start("refused");
    fake.vault.lock().unwrap().refuse = true;
    assert_eq!(fake.logins(SITE), Err(Error::Denied));
    assert!(!fake.keys().exists());
}

#[test]
fn a_closed_keepassxc_is_reported() {
    let fake = Fake::start("closed");
    let missing = fake.dir.join("absent");
    assert_eq!(
        logins(&missing, &fake.keys(), SITE),
        Err(Error::Unreachable)
    );
}

#[test]
fn saving_adds_then_updates_the_same_login() {
    let fake = Fake::start("save");
    assert_eq!(fake.save(SITE, "ada", "un"), Ok(Saved::Added));
    assert_eq!(fake.save(SITE, "ada", "deux"), Ok(Saved::Updated));
    assert_eq!(fake.save(SITE, "grace", "trois"), Ok(Saved::Added));
    let found = fake.logins(SITE).unwrap();
    let pairs: Vec<_> = found
        .iter()
        .map(|l| (l.login.as_str(), l.password.as_str()))
        .collect();
    assert_eq!(pairs, [("ada", "deux"), ("grace", "trois")]);
}

#[test]
fn a_reply_with_the_wrong_nonce_is_rejected() {
    let fake = Fake::start("nonce");
    fake.vault.lock().unwrap().wrong_nonce = true;
    assert!(matches!(fake.logins(SITE), Err(Error::Failed(_))));
}

#[test]
fn base64_matches_the_standard_vectors() {
    for (plain, coded) in [
        ("", ""),
        ("f", "Zg=="),
        ("fo", "Zm8="),
        ("foo", "Zm9v"),
        ("foob", "Zm9vYg=="),
        ("foobar", "Zm9vYmFy"),
    ] {
        assert_eq!(base64(plain.as_bytes()), coded);
        assert_eq!(unbase64(coded).as_deref(), Some(plain.as_bytes()));
    }
    assert_eq!(base64(&[0xfb, 0xff]), "+/8=");
    for bad in ["Z", "Zg=", "Z===", "Zg==Zg==", "Zm9*"] {
        assert_eq!(unbase64(bad), None, "{bad}");
    }
}

#[test]
fn the_nonce_increments_like_sodium() {
    let mut nonce = [0; 24];
    nonce[0] = 0xff;
    let mut expected = [0; 24];
    expected[1] = 1;
    assert_eq!(increment(nonce), expected);
    assert_eq!(increment([0xff; 24]), [0; 24]);
}

/// Pour essayer l'application sans toucher au vrai KeePassXC :
/// `PETREL_FAKE_KPXC=/tmp/x cargo test serve_fake_keepassxc -- --ignored`, puis lancer Petrel
/// avec `PETREL_KPXC_SOCKET=/tmp/x`. Deux comptes existent pour toute page de `127.0.0.1:8766/deux`.
#[test]
#[ignore = "serveur d'essai, à lancer à la main"]
fn serve_fake_keepassxc() {
    let path = std::env::var("PETREL_FAKE_KPXC").expect("PETREL_FAKE_KPXC");
    let _ = fs::remove_file(&path);
    let entry = |url: &str, login: &str, password: &str, uuid: &str| {
        (url.into(), login.into(), password.into(), uuid.into())
    };
    let vault = Arc::new(Mutex::new(Vault {
        hash: "base-essai".into(),
        entries: vec![
            entry(
                "http://127.0.0.1:8766/login.html",
                "ada",
                "s\"ecret é}{",
                "u1",
            ),
            entry("http://127.0.0.1:8766/deux.html", "ada", "un", "u2"),
            entry("http://127.0.0.1:8766/deux.html", "grace", "deux", "u3"),
            entry(
                "http://127.0.0.1:8766/etapes.html",
                "ada@exemple.test",
                "x",
                "u4",
            ),
            entry("http://127.0.0.1:8766/lent.html", "ada", "x", "u5"),
        ],
        ..Vault::default()
    }));
    serve(UnixListener::bind(path).unwrap(), Arc::clone(&vault));
    thread::sleep(std::time::Duration::from_secs(600));
}

fn hex(text: &str) -> Vec<u8> {
    let digits: Vec<u8> = text.bytes().filter(u8::is_ascii_hexdigit).collect();
    digits
        .chunks(2)
        .map(|pair| u8::from_str_radix(std::str::from_utf8(pair).unwrap(), 16).unwrap())
        .collect()
}

/// Vecteur officiel de libsodium (`test/default/box.c` et `box.exp`), la bibliothèque de KeePassXC.
#[test]
fn sealing_is_byte_for_byte_libsodium() {
    let secret: [u8; 32] = hex("77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a")
        .try_into()
        .unwrap();
    let public: [u8; 32] = hex("de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f")
        .try_into()
        .unwrap();
    let nonce: [u8; 24] = hex("69696ee955b62b73cd62bda875fc73d68219e0036b7a0b37")
        .try_into()
        .unwrap();
    let plain = hex("
        be075fc53c81f2d5cf141316ebeb0c7b5228c52a4c62cbd44b66849b64244ffc
        e5ecbaaf33bd751a1ac728d45e6c61296cdc3c01233561f41db66cce314adb31
        0e3be8250c46f06dceea3a7fa1348057e2f6556ad6b1318a024a838f21af1fde
        048977eb48f59ffd4924ca1c60902e52f0a089bc76897040e082f93776384864
        5e0705");
    let sealed = hex("
        f3ffc7703f9400e52a7dfb4b3d3305d9 8e993b9f48681273c29650ba32fc76ce
        48332ea7164d96a4476fb8c531a1186a c0dfc17c98dce87b4da7f011ec48c972
        71d2c20f9b928fe2270d6fb863d51738 b48eeee314a7cc8ab932164548e526ae
        90224368517acfeabd6bb3732bc0e9da 99832b61ca01b6de56244a9e88d5f9b3
        7973f622a43d14a6599b1f654cb45a74 e355a5");

    let cipher = SalsaBox::new(&PublicKey::from(public), &SecretKey::from(secret));

    assert_eq!(seal(&cipher, &nonce, &plain), Some(sealed.clone()));
    assert_eq!(open(&cipher, &nonce, &sealed), Some(plain));
}

//! JSON minimal : juste ce qu'il faut pour parler à KeePassXC, sans dépendance.

#[derive(Debug, PartialEq)]
pub enum Value {
    Null,
    Bool(bool),
    /// Gardé tel quel : aucun appelant ne calcule avec.
    Number(String),
    String(String),
    Array(Vec<Value>),
    Object(Vec<(String, Value)>),
}

/// Au-delà, le document est refusé plutôt que d'épuiser la pile.
const MAX_DEPTH: usize = 32;

impl Value {
    /// Champ d'un objet.
    pub fn get(&self, key: &str) -> Option<&Value> {
        match self {
            Self::Object(fields) => fields.iter().find(|(k, _)| k == key).map(|(_, v)| v),
            _ => None,
        }
    }

    pub fn str(&self) -> Option<&str> {
        match self {
            Self::String(text) => Some(text),
            _ => None,
        }
    }
}

/// Un document complet ; `None` s'il est tronqué ou mal formé.
pub fn parse(text: &str) -> Option<Value> {
    let (value, used) = parse_first(text)?;
    let rest = text[used..].trim_matches([' ', '\t', '\n', '\r']);
    rest.is_empty().then_some(value)
}

/// Le premier document d'un flux, et le nombre d'octets qu'il occupe.
pub fn parse_first(text: &str) -> Option<(Value, usize)> {
    let mut reader = Reader { text, at: 0 };
    let value = reader.value(0)?;
    Some((value, reader.at))
}

/// Chaîne JSON, guillemets compris.
pub fn quote(text: &str) -> String {
    let mut out = String::with_capacity(text.len() + 2);
    out.push('"');
    for c in text.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if c < ' ' => out.push_str(&format!("\\u{:04x}", u32::from(c))),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

struct Reader<'a> {
    text: &'a str,
    at: usize,
}

impl Reader<'_> {
    fn peek(&self) -> Option<u8> {
        self.text.as_bytes().get(self.at).copied()
    }

    fn skip_spaces(&mut self) {
        while matches!(self.peek(), Some(b' ' | b'\t' | b'\n' | b'\r')) {
            self.at += 1;
        }
    }

    fn eat(&mut self, byte: u8) -> bool {
        self.skip_spaces();
        let found = self.peek() == Some(byte);
        self.at += usize::from(found);
        found
    }

    fn value(&mut self, depth: usize) -> Option<Value> {
        if depth > MAX_DEPTH {
            return None;
        }
        self.skip_spaces();
        match self.peek()? {
            b'{' => self.object(depth),
            b'[' => self.array(depth),
            b'"' => self.string().map(Value::String),
            b'-' | b'0'..=b'9' => self.number(),
            _ => [
                ("true", Value::Bool(true)),
                ("false", Value::Bool(false)),
                ("null", Value::Null),
            ]
            .into_iter()
            .find_map(|(word, value)| {
                self.text[self.at..].starts_with(word).then(|| {
                    self.at += word.len();
                    value
                })
            }),
        }
    }

    fn object(&mut self, depth: usize) -> Option<Value> {
        self.at += 1;
        let mut fields = Vec::new();
        if self.eat(b'}') {
            return Some(Value::Object(fields));
        }
        loop {
            self.skip_spaces();
            let key = self.string()?;
            if !self.eat(b':') {
                return None;
            }
            fields.push((key, self.value(depth + 1)?));
            if self.eat(b'}') {
                return Some(Value::Object(fields));
            }
            if !self.eat(b',') {
                return None;
            }
        }
    }

    fn array(&mut self, depth: usize) -> Option<Value> {
        self.at += 1;
        let mut items = Vec::new();
        if self.eat(b']') {
            return Some(Value::Array(items));
        }
        loop {
            items.push(self.value(depth + 1)?);
            if self.eat(b']') {
                return Some(Value::Array(items));
            }
            if !self.eat(b',') {
                return None;
            }
        }
    }

    fn number(&mut self) -> Option<Value> {
        let start = self.at;
        while matches!(
            self.peek(),
            Some(b'0'..=b'9' | b'-' | b'+' | b'.' | b'e' | b'E')
        ) {
            self.at += 1;
        }
        let number = &self.text[start..self.at];
        number.parse::<f64>().ok()?;
        Some(Value::Number(number.to_owned()))
    }

    fn string(&mut self) -> Option<String> {
        if self.peek()? != b'"' {
            return None;
        }
        self.at += 1;
        let mut out = String::new();
        loop {
            let c = self.text[self.at..].chars().next()?;
            self.at += c.len_utf8();
            match c {
                '"' => return Some(out),
                '\\' => out.push(self.escape()?),
                c if c < ' ' => return None,
                c => out.push(c),
            }
        }
    }

    fn escape(&mut self) -> Option<char> {
        let c = self.peek()?;
        self.at += 1;
        Some(match c {
            b'"' => '"',
            b'\\' => '\\',
            b'/' => '/',
            b'b' => '\u{8}',
            b'f' => '\u{c}',
            b'n' => '\n',
            b'r' => '\r',
            b't' => '\t',
            b'u' => {
                let high = self.hex4()?;
                if !(0xD800..0xDC00).contains(&high) {
                    return char::from_u32(high);
                }
                // Moitié haute d'une paire : la moitié basse doit suivre.
                if !self.text[self.at..].starts_with("\\u") {
                    return None;
                }
                self.at += 2;
                let low = self.hex4()?;
                if !(0xDC00..0xE000).contains(&low) {
                    return None;
                }
                return char::from_u32(0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00));
            }
            _ => return None,
        })
    }

    fn hex4(&mut self) -> Option<u32> {
        let digits = self.text.get(self.at..self.at + 4)?;
        if !digits.bytes().all(|b| b.is_ascii_hexdigit()) {
            return None;
        }
        self.at += 4;
        u32::from_str_radix(digits, 16).ok()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn text(value: &str) -> Value {
        Value::String(value.to_owned())
    }

    #[test]
    fn reads_nested_objects_and_arrays() {
        let doc = parse(r#" {"count":"1", "entries":[{"login":"a","ok":true,"n":-2.5e3,"x":null}],"e":[],"o":{}} "#).unwrap();
        assert_eq!(doc.get("count").and_then(Value::str), Some("1"));
        let Some(Value::Array(entries)) = doc.get("entries") else {
            panic!("entries")
        };
        assert_eq!(entries[0].get("login"), Some(&text("a")));
        assert_eq!(entries[0].get("ok"), Some(&Value::Bool(true)));
        assert_eq!(
            entries[0].get("n"),
            Some(&Value::Number("-2.5e3".to_owned()))
        );
        assert_eq!(entries[0].get("x"), Some(&Value::Null));
        assert_eq!(doc.get("e"), Some(&Value::Array(vec![])));
        assert_eq!(doc.get("o"), Some(&Value::Object(vec![])));
        assert_eq!(doc.get("absent"), None);
    }

    #[test]
    fn decodes_escapes_including_surrogate_pairs() {
        let doc = parse(r#""a\"b\\c\/d\n\té😀}é""#).unwrap();
        assert_eq!(doc, text("a\"b\\c/d\n\té😀}é"));
    }

    #[test]
    fn refuses_truncated_or_malformed_text() {
        for bad in [
            "",
            "{",
            r#"{"a":"#,
            r#"{"a":"b""#,
            r#""abc"#,
            "[1,]",
            r#"{"a" 1}"#,
            "tru",
            "{} {}",
            r#""\ud83d""#,
            r#""\q""#,
            "\"a\nb\"",
        ] {
            assert_eq!(parse(bad), None, "{bad:?}");
        }
    }

    #[test]
    fn splits_documents_glued_in_a_stream() {
        let stream = r#"{"a":"}"} {"b":1}{"c""#;
        let (first, used) = parse_first(stream).unwrap();
        assert_eq!(first.get("a"), Some(&text("}")));
        let (second, more) = parse_first(&stream[used..]).unwrap();
        assert_eq!(second.get("b"), Some(&Value::Number("1".to_owned())));
        assert_eq!(parse_first(&stream[used + more..]), None);
    }

    #[test]
    fn refuses_absurd_nesting() {
        assert_eq!(parse(&"[".repeat(100_000)), None);
    }

    #[test]
    fn quoted_text_reads_back_identical() {
        let original = "mot de passe \"}\\{\n\r\t\u{1}é😀";
        assert_eq!(parse(&quote(original)), Some(text(original)));
        assert_eq!(quote("a\u{1}"), "\"a\\u0001\"");
    }
}

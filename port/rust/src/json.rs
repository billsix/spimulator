//! JSON output, for the graphical front end ([`crate::session`]).
//!
//! The port has no dependencies, and it only ever writes JSON, so this is a
//! value type and its writer.  The text is what Python's `json.dumps` gives
//! with `ensure_ascii=False` and no spaces, so the two ports' sessions can
//! be compared byte for byte.
//!
//! # Examples
//!
//! ```
//! use spimulator::json::Json;
//!
//! let value: Json = Json::Object(vec![
//!     ("name", Json::from("a \"b\"\n")),
//!     ("list", Json::List(vec![Json::from(1), Json::Null, Json::from(true)])),
//! ]);
//! assert_eq!(value.to_string(), r#"{"name":"a \"b\"\n","list":[1,null,true]}"#);
//! ```

use std::fmt::{self, Display, Formatter, Write};

/// A JSON value.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Json {
    /// `null`.
    Null,
    /// `true` or `false`.
    Bool(bool),
    /// A whole number; the session has no others.
    Number(i64),
    /// Text.
    Text(String),
    /// `[...]`.
    List(Vec<Json>),
    /// `{...}`, its members in the order given.
    Object(Vec<(&'static str, Json)>),
}

impl Json {
    /// The value of an object's member, or [`Json::Null`].
    pub(crate) fn member(&self, name: &str) -> &Json {
        match self {
            Json::Object(members) => members
                .iter()
                .find(|(known, _): &&(&str, Json)| *known == name)
                .map_or(&Json::Null, |(_, value): &(&str, Json)| value),
            _ => &Json::Null,
        }
    }

    /// The items of a list; none for another value.
    pub(crate) fn items(&self) -> &[Json] {
        match self {
            Json::List(items) => items,
            _ => &[],
        }
    }

    /// A number, or 0 for another value.
    pub(crate) fn number(&self) -> i64 {
        match self {
            Json::Number(value) => *value,
            _ => 0,
        }
    }

    /// A text, or "" for another value.
    pub(crate) fn text(&self) -> &str {
        match self {
            Json::Text(text) => text,
            _ => "",
        }
    }
}

impl From<bool> for Json {
    fn from(value: bool) -> Self {
        Json::Bool(value)
    }
}

impl From<i32> for Json {
    fn from(value: i32) -> Self {
        Json::Number(i64::from(value))
    }
}

impl From<u32> for Json {
    fn from(value: u32) -> Self {
        Json::Number(i64::from(value))
    }
}

impl From<usize> for Json {
    fn from(value: usize) -> Self {
        Json::Number(i64::try_from(value).unwrap_or(i64::MAX))
    }
}

impl From<&str> for Json {
    fn from(value: &str) -> Self {
        Json::Text(value.to_string())
    }
}

impl From<String> for Json {
    fn from(value: String) -> Self {
        Json::Text(value)
    }
}

impl From<&[u8]> for Json {
    /// Text from the engine, whose bytes need not be UTF-8.
    fn from(value: &[u8]) -> Self {
        Json::Text(String::from_utf8_lossy(value).into_owned())
    }
}

/// Write `text` as a JSON string.
fn write_text(formatter: &mut Formatter<'_>, text: &str) -> fmt::Result {
    formatter.write_char('"')?;
    for c in text.chars() {
        match c {
            '"' => formatter.write_str("\\\"")?,
            '\\' => formatter.write_str("\\\\")?,
            '\n' => formatter.write_str("\\n")?,
            '\r' => formatter.write_str("\\r")?,
            '\t' => formatter.write_str("\\t")?,
            '\u{8}' => formatter.write_str("\\b")?,
            '\u{c}' => formatter.write_str("\\f")?,
            _ if u32::from(c) < 0x20 => write!(formatter, "\\u{:04x}", u32::from(c))?,
            _ => formatter.write_char(c)?,
        }
    }
    formatter.write_char('"')
}

impl Display for Json {
    fn fmt(&self, formatter: &mut Formatter<'_>) -> fmt::Result {
        match self {
            Json::Null => formatter.write_str("null"),
            Json::Bool(value) => write!(formatter, "{value}"),
            Json::Number(value) => write!(formatter, "{value}"),
            Json::Text(text) => write_text(formatter, text),
            Json::List(items) => {
                formatter.write_char('[')?;
                for (index, item) in items.iter().enumerate() {
                    if index > 0 {
                        formatter.write_char(',')?;
                    }
                    write!(formatter, "{item}")?;
                }
                formatter.write_char(']')
            }
            Json::Object(members) => {
                formatter.write_char('{')?;
                for (index, (name, value)) in members.iter().enumerate() {
                    if index > 0 {
                        formatter.write_char(',')?;
                    }
                    write_text(formatter, name)?;
                    formatter.write_char(':')?;
                    write!(formatter, "{value}")?;
                }
                formatter.write_char('}')
            }
        }
    }
}

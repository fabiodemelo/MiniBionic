//! Decodes the JSON that `lms ps --json` and `lms ls --json` print.
use super::models::{DiskModel, LoadedModel, ModelActivity};
use serde::Deserialize;

#[derive(Debug, PartialEq, Eq)]
pub enum DecodeError {
    NoJson,
    Invalid(String),
}

impl std::fmt::Display for DecodeError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::NoJson => write!(f, "lms printed no model list"),
            Self::Invalid(why) => write!(f, "couldn't read the model list: {why}"),
        }
    }
}

#[derive(Deserialize)]
struct Quantization {
    name: Option<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Row {
    #[serde(rename = "type")]
    kind: Option<String>,
    model_key: String,
    display_name: Option<String>,
    identifier: Option<String>,
    size_bytes: Option<i64>,
    context_length: Option<i64>,
    status: Option<String>,
    queued: Option<i64>,
    engine: Option<String>,
    params_string: Option<String>,
    quantization: Option<Quantization>,
    last_used_time: Option<i64>,
}

pub fn decode_loaded(text: &str) -> Result<Vec<LoadedModel>, DecodeError> {
    Ok(rows(text)?
        .into_iter()
        .map(|row| {
            let activity = ModelActivity::from_raw(row.status.as_deref());
            LoadedModel {
                display_name: row.display_name.unwrap_or_else(|| row.model_key.clone()),
                identifier: row.identifier.unwrap_or_else(|| row.model_key.clone()),
                model_key: row.model_key,
                size_bytes: row.size_bytes,
                context_length: row.context_length,
                activity_label: activity.label(),
                busy: activity.is_busy(),
                activity,
                queued: row.queued.unwrap_or(0),
                engine: row.engine,
                quantization_name: row.quantization.and_then(|q| q.name),
                last_used_time: row.last_used_time,
            }
        })
        .collect())
}

/// Chat models only: embedding models can't be talked to, so they're left out.
pub fn decode_disk(text: &str) -> Result<Vec<DiskModel>, DecodeError> {
    Ok(rows(text)?
        .into_iter()
        .filter(|row| row.kind.as_deref() != Some("embedding"))
        .map(|row| DiskModel {
            display_name: row.display_name.unwrap_or_else(|| row.model_key.clone()),
            model_key: row.model_key,
            size_bytes: row.size_bytes,
            params_string: row.params_string,
            quantization_name: row.quantization.and_then(|q| q.name),
        })
        .collect())
}

/// `lms` can print status lines before the JSON; start at the first "[".
fn rows(text: &str) -> Result<Vec<Row>, DecodeError> {
    let start = text.find('[').ok_or(DecodeError::NoJson)?;
    serde_json::from_str(text[start..].trim_end()).map_err(|e| DecodeError::Invalid(e.to_string()))
}

#[cfg(test)]
mod tests {
    use super::*;

    const PS_JSON: &str = r#"
    [{"type":"llm","modelKey":"thinkingmachines/inkling-2-mini","displayName":"Inkling 2 Mini",
      "sizeBytes":17292418928,"identifier":"thinkingmachines/inkling-2-mini","contextLength":131072,
      "status":"generating","queued":1,"engine":"omlx","quantization":{"name":"NVFP4","bits":4}},
     {"type":"embedding","modelKey":"nomic","displayName":"Nomic Embed","sizeBytes":84106624,
      "identifier":"nomic","status":"idle"}]
    "#;

    #[test]
    fn parses_loaded_models_and_their_status() {
        let models = decode_loaded(PS_JSON).unwrap();
        assert_eq!(models.len(), 2);
        assert_eq!(models[0].display_name, "Inkling 2 Mini");
        assert_eq!(models[0].activity, ModelActivity::Generating);
        assert!(models[0].busy);
        assert_eq!(models[0].quantization_name.as_deref(), Some("NVFP4"));
        assert_eq!(models[0].context_length, Some(131_072));
        assert_eq!(models[0].queued, 1);
        assert_eq!(models[1].activity, ModelActivity::Idle);
    }

    #[test]
    fn ignores_text_printed_before_the_json() {
        let models = decode_loaded(&format!("Waking up the server...\r\n{PS_JSON}")).unwrap();
        assert_eq!(models.len(), 2);
    }

    #[test]
    fn unknown_status_becomes_other_not_a_failure() {
        let json = r#"[{"modelKey":"a","displayName":"A","identifier":"a","status":"warming"}]"#;
        assert_eq!(
            decode_loaded(json).unwrap()[0].activity,
            ModelActivity::Other("warming".into())
        );
    }

    #[test]
    fn missing_names_fall_back_to_the_model_key() {
        let models = decode_loaded(r#"[{"modelKey":"k"}]"#).unwrap();
        assert_eq!(models[0].display_name, "k");
        assert_eq!(models[0].identifier, "k");
    }

    #[test]
    fn parses_models_on_disk_and_hides_embedding_models() {
        let json = r#"
        [{"type":"llm","modelKey":"q","displayName":"Qwen4 35B","sizeBytes":35221026481,"paramsString":"35B"},
         {"type":"embedding","modelKey":"e","displayName":"Embed","sizeBytes":1}]
        "#;
        let models = decode_disk(json).unwrap();
        assert_eq!(
            models
                .iter()
                .map(|m| m.model_key.as_str())
                .collect::<Vec<_>>(),
            ["q"]
        );
        assert_eq!(models[0].params_string.as_deref(), Some("35B"));
    }

    #[test]
    fn empty_list_is_fine() {
        assert!(decode_loaded("[]").unwrap().is_empty());
        assert!(decode_disk("[]\n").unwrap().is_empty());
    }

    #[test]
    fn no_json_gives_a_readable_error() {
        assert_eq!(
            decode_loaded("error: not running").unwrap_err(),
            DecodeError::NoJson
        );
    }

    #[test]
    fn broken_json_is_an_error_not_a_panic() {
        assert!(matches!(decode_loaded("[{"), Err(DecodeError::Invalid(_))));
    }
}

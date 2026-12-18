//! Display an adjacent Label sequence. The structural reader has already
//! separated the name from the optional component body. Never run code to
//! draw a hint: resolve just literal scalar bindings and instance fields.
use crate::analysis::Analysis;
use crate::body_reader::{label_room, ScalarForm::*, ScalarUse::*};
use crate::evaluate::Value;
use crate::model::{Declaration, Token};
use crate::structure::{path_names, scalar_slice};

axiom_records!(inline);

pub fn parts(d: &Declaration) -> Option<&[Token]> {
    if d.kind == "instance"
        && crate::parser::unnamed(d)
        && d.annotation.as_ref()?.first()?.text == "Label"
    {
        d.value.as_deref()
    } else {
        None
    }
}

pub fn binding(
    analysis: &Analysis,
    owner: &Declaration,
    path: &[String],
    held: &[(String, Value)],
) -> Option<Value> {
    let found = analysis.named(path, owner);
    let [target] = found.as_slice() else {
        return None;
    };
    if target.kind != "value" {
        return None;
    }
    if target.uri == owner.uri && target.scope.is_empty() {
        if let Some((_, value)) = held.iter().find(|(key, _)| key == &target.name) {
            return Some(value.clone());
        }
    }
    crate::events::literal(target, PreviewBinding)
}

// Evaluation in a component body supplies local bindings instead.
pub fn compose(
    tokens: &[Token],
    mut resolve: impl FnMut(&[String]) -> Option<Value>,
    mut references: Option<&mut Vec<Conversion>>,
) -> Option<String> {
    let mut out = String::new();
    let mut rest = tokens;
    while !rest.is_empty() {
        let part = scalar_slice(rest, LabelFragment);
        let (input, tail) = rest.split_at_checked(part.after as usize)?;
        let token = input.first()?;
        let text = match part.form {
            QuotedScalar => crate::render::text_of(token)?,
            NamedScalar => {
                let path = path_names(input);
                let value = resolve(&path)?;
                let ty = match &value {
                    Value::Text(_) => "Text",
                    Value::Number(n) if n.is_finite() => "Number",
                    Value::Truth(_) => "Bool",
                    _ => return None,
                };
                let text = value.said();
                if let Some(refs) = &mut references {
                    if !label_room(0, text.len() as i64, true) {
                        return None;
                    }
                    refs.push(Conversion {
                        start: token.start,
                        end: input.last()?.end,
                        detail: format!(
                            "{}: {ty} → Text   {} → {:?}",
                            path.join("."),
                            value.written(),
                            text
                        ),
                    });
                }
                text
            }
            _ => return None,
        };
        if !label_room(out.len() as i64, text.len() as i64, references.is_some()) {
            return None;
        }
        out.push_str(&text);
        rest = tail;
    }
    Some(out)
}

pub fn preview(analysis: &Analysis, d: &Declaration) -> Option<Preview> {
    let tokens = parts(d)?;
    let mut references = vec![];
    let text = compose(
        tokens,
        |path| binding(analysis, d, path, &[]),
        Some(&mut references),
    )
    .filter(|s| !s.contains(['\r', '\n']));
    Some(Preview {
        start: d.start,
        end: tokens.last()?.end,
        text,
        references,
    })
}

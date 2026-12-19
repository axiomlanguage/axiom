//! Solids: a body in space, said as a set (docs/sketch/40-solids.axiom).
//!
//! A solid is the set of the points it fills. So the operators of sets build a
//! solid from others: `a | b` is both together, `a & b` what they share and
//! `a \ b` the first without the second. A shape is an instance of one of the
//! sets this module knows (`Box`, `Cylinder`, `Ball`, `Cone`), with its sizes
//! as fields; `Move`, `Turn`, `Row`, `Ring` and `Mirror` make a solid from
//! another one, named in their field `part`. Lengths are millimetres, angles
//! degrees, and z points up.
//!
//! What a face is made of is a `Material` (its colour, how much of a metal it
//! is, how rough, how much it glows), named in the field `material` of a shape
//! or of a solid made from another; a `Light` stands somewhere and shines at
//! the solid. Neither is a solid: they say how one is drawn.
//!
//! These names are known only where a text does not declare them itself: a
//! text with a type `Row` of its own keeps it, and nothing here reads it.
//!
//! The core reads the tree of a solid and the box it stands in; it draws
//! nothing. What cannot be read is a note on the solid, not a finding of
//! `check`: the language itself holds none of this yet.
use crate::analysis::{plain_path, value_path, Analysis, Bounds};
use crate::model::{Declaration, Reference, Token};
use crate::parser::instance_kind;
use serde::Serialize;

/// The shapes: each stands with its middle at the origin until it is placed.
pub const SHAPES: &[&str] = &["Box", "Cylinder", "Ball", "Cone"];
/// What makes a solid from another one.
pub const MADE: &[&str] = &["Move", "Turn", "Row", "Ring", "Mirror"];

/// How a solid is drawn: what its faces are made of and what lights them.
pub const LOOKS: &[&str] = &["Material", "Light"];

/// A name of this module: the set of all solids, a shape, a way to make one,
/// or a part of how one is drawn.
pub fn known(name: &str) -> bool {
    name == "Solid" || SHAPES.contains(&name) || MADE.contains(&name) || LOOKS.contains(&name)
}

/// Whether a reference is the axis a solid names: the `y` of `along = y`
/// points at no declaration, it is one of the three directions of space.
pub fn axis_named(declarations: &[Declaration], r: &Reference) -> bool {
    let [name] = r.path.as_slice() else {
        return false;
    };
    if !["x", "y", "z"].contains(&name.as_str()) {
        return false;
    }
    declarations.iter().any(|d| {
        ["along", "about", "across"].contains(&d.name.as_str())
            && d.value.as_ref().is_some_and(
                |v| matches!(v.as_slice(), [t] if t.start == r.start && t.end == r.end),
            )
            && declarations.iter().any(|owner| {
                instance_kind(&owner.kind)
                    && owner.path == d.scope
                    && owner
                        .annotation
                        .as_deref()
                        .and_then(plain_path)
                        .is_some_and(|p| matches!(p.as_slice(), [n] if known(n)))
            })
    })
}

/// The fields a solid of this type takes.
fn fields_of(ty: &str) -> &'static [&'static str] {
    match ty {
        "Box" => &["wide", "deep", "high", "round", "x", "y", "z", "material"],
        "Cylinder" => &[
            "radius", "high", "round", "along", "x", "y", "z", "material",
        ],
        "Ball" => &["radius", "x", "y", "z", "material"],
        "Cone" => &["radius", "top", "high", "along", "x", "y", "z", "material"],
        "Move" | "Turn" => &["part", "x", "y", "z", "material"],
        "Row" => &["part", "count", "x", "y", "z", "material"],
        "Ring" => &["part", "count", "about", "material"],
        "Mirror" => &["part", "across", "material"],
        "Material" => &["colour", "metal", "rough", "glow"],
        "Light" => &["x", "y", "z", "colour", "strength"],
        _ => &[],
    }
}

/// More copies than this are not drawn.
const COPIES: f64 = 64.0;

#[derive(Clone, Debug, Serialize, PartialEq)]
#[serde(tag = "kind", rename_all = "lowercase")]
pub enum Node {
    /// `id` names the instance the shape is written as (`Solids::sources`).
    Box {
        id: usize,
        size: [f64; 3],
        round: f64,
    },
    /// Its axis is z.
    Cylinder {
        id: usize,
        radius: f64,
        high: f64,
        round: f64,
    },
    Ball {
        id: usize,
        radius: f64,
    },
    /// Its axis is z: `radius` at the bottom, `top` at the top.
    Cone {
        id: usize,
        radius: f64,
        top: f64,
        high: f64,
    },
    Move {
        by: [f64; 3],
        part: Box<Node>,
    },
    /// Degrees about x, then y, then z, through the origin.
    Turn {
        by: [f64; 3],
        part: Box<Node>,
    },
    /// `count` copies, each `step` further than the one before.
    Row {
        count: usize,
        step: [f64; 3],
        part: Box<Node>,
    },
    /// `count` copies, turned evenly about an axis (0 x, 1 y, 2 z).
    Ring {
        count: usize,
        about: usize,
        part: Box<Node>,
    },
    /// The part and its image on the other side of the plane through the origin.
    Mirror {
        across: usize,
        part: Box<Node>,
    },
    Union {
        parts: Vec<Node>,
    },
    Common {
        parts: Vec<Node>,
    },
    Without {
        parts: Vec<Node>,
    },
}

axiom_records!(solid);

/// A colour written as a text: `"#c0392b"` or `"#c32"`.
fn colour_of(text: &str) -> Option<[f64; 3]> {
    let hex = text.trim_matches('"').strip_prefix('#')?;
    if !hex.chars().all(|c| c.is_ascii_hexdigit()) {
        return None;
    }
    let part = |at: usize, long: bool| {
        let digits = if long {
            hex[at * 2..at * 2 + 2].to_string()
        } else {
            hex[at..=at].repeat(2)
        };
        u8::from_str_radix(&digits, 16)
            .ok()
            .map(|n| f64::from(n) / 255.0)
    };
    match hex.len() {
        3 => Some([part(0, false)?, part(1, false)?, part(2, false)?]),
        6 => Some([part(0, true)?, part(1, true)?, part(2, true)?]),
        _ => None,
    }
}

type Corners = ([f64; 3], [f64; 3]);

fn turned(p: [f64; 3], by: [f64; 3]) -> [f64; 3] {
    let [mut x, mut y, mut z] = p;
    let (s, c) = by[0].to_radians().sin_cos();
    (y, z) = (y * c - z * s, y * s + z * c);
    let (s, c) = by[1].to_radians().sin_cos();
    (x, z) = (x * c + z * s, -x * s + z * c);
    let (s, c) = by[2].to_radians().sin_cos();
    (x, y) = (x * c - y * s, x * s + y * c);
    [x, y, z]
}

fn around(points: impl IntoIterator<Item = [f64; 3]>) -> Option<Corners> {
    let mut found: Option<Corners> = None;
    for p in points {
        let (low, high) = found.get_or_insert((p, p));
        for i in 0..3 {
            low[i] = low[i].min(p[i]);
            high[i] = high[i].max(p[i]);
        }
    }
    found
}

fn corners((low, high): Corners) -> Vec<[f64; 3]> {
    let mut out = vec![];
    for x in [low[0], high[0]] {
        for y in [low[1], high[1]] {
            for z in [low[2], high[2]] {
                out.push([x, y, z]);
            }
        }
    }
    out
}

/// The turn of copy `i` of `count` about an axis: the copies stand evenly around it.
fn ring_turn(about: usize, i: usize, count: usize) -> [f64; 3] {
    let mut by = [0.0; 3];
    by[about.min(2)] = 360.0 * i as f64 / count.max(1) as f64;
    by
}

/// The box a solid stands in. It is never too small; for a turned part it
/// can be larger than the part, and for `a & b` and `a \ b` as well.
pub fn bounds(node: &Node) -> Option<Corners> {
    match node {
        Node::Box { size, .. } => Some((size.map(|s| -s / 2.0), size.map(|s| s / 2.0))),
        Node::Cylinder { radius, high, .. } => Some((
            [-radius, -radius, -high / 2.0],
            [*radius, *radius, high / 2.0],
        )),
        Node::Ball { radius, .. } => Some(([-radius; 3], [*radius; 3])),
        Node::Cone {
            radius, top, high, ..
        } => {
            let r = radius.max(*top);
            Some(([-r, -r, -high / 2.0], [r, r, high / 2.0]))
        }
        Node::Move { by, part } => {
            let (low, high) = bounds(part)?;
            let shift = |p: [f64; 3]| [p[0] + by[0], p[1] + by[1], p[2] + by[2]];
            Some((shift(low), shift(high)))
        }
        Node::Turn { by, part } => {
            around(corners(bounds(part)?).into_iter().map(|p| turned(p, *by)))
        }
        Node::Row { count, step, part } => {
            let (low, high) = bounds(part)?;
            let far = (*count as f64 - 1.0).max(0.0);
            let last = |p: [f64; 3]| {
                [
                    p[0] + step[0] * far,
                    p[1] + step[1] * far,
                    p[2] + step[2] * far,
                ]
            };
            around([low, high, last(low), last(high)])
        }
        Node::Ring { count, about, part } => {
            let own = corners(bounds(part)?);
            around((0..*count).flat_map(|i| {
                let by = ring_turn(*about, i, *count);
                own.iter().map(move |p| turned(*p, by)).collect::<Vec<_>>()
            }))
        }
        Node::Mirror { across, part } => {
            let (low, high) = bounds(part)?;
            let flip = |mut p: [f64; 3]| {
                p[(*across).min(2)] = -p[(*across).min(2)];
                p
            };
            around([low, high, flip(low), flip(high)])
        }
        Node::Union { parts } => around(
            parts
                .iter()
                .filter_map(bounds)
                .flat_map(|(low, high)| [low, high]),
        ),
        Node::Common { parts } => {
            let mut found: Option<Corners> = None;
            for part in parts {
                let (low, high) = bounds(part)?;
                found = Some(match found {
                    None => (low, high),
                    Some((l, h)) => {
                        let mut next = (l, h);
                        for i in 0..3 {
                            next.0[i] = l[i].max(low[i]);
                            next.1[i] = h[i].min(high[i]);
                        }
                        next
                    }
                });
            }
            found.filter(|(low, high)| (0..3).all(|i| low[i] <= high[i]))
        }
        Node::Without { parts } => parts.first().and_then(bounds),
    }
}

fn ids_of(node: &Node, out: &mut Vec<usize>) {
    match node {
        Node::Box { id, .. }
        | Node::Cylinder { id, .. }
        | Node::Ball { id, .. }
        | Node::Cone { id, .. } => {
            if !out.contains(id) {
                out.push(*id);
            }
        }
        Node::Move { part, .. }
        | Node::Turn { part, .. }
        | Node::Row { part, .. }
        | Node::Ring { part, .. }
        | Node::Mirror { part, .. } => ids_of(part, out),
        Node::Union { parts } | Node::Common { parts } | Node::Without { parts } => {
            for part in parts {
                ids_of(part, out);
            }
        }
    }
}

fn number_of(tokens: &[&Token]) -> Option<f64> {
    let number = match tokens {
        [t] if t.kind == "number" => t.text.parse::<f64>().ok(),
        [sign, t] if t.kind == "number" && sign.text == "-" => {
            t.text.parse::<f64>().ok().map(|n| -n)
        }
        [sign, t] if t.kind == "number" && sign.text == "+" => t.text.parse::<f64>().ok(),
        _ => None,
    };
    number.filter(|n| n.is_finite())
}

struct Reader<'a> {
    analysis: &'a Analysis,
    sources: Vec<Source>,
    materials: Vec<Material>,
    /// The solids being read, outermost first: a solid that names itself ends there.
    open: Vec<(String, usize)>,
    notes: Vec<String>,
}

impl<'a> Reader<'a> {
    fn note(&mut self, text: String) {
        if !self.notes.contains(&text) {
            self.notes.push(text);
        }
    }
    /// The declaration with the same place, as the analysis holds it.
    fn held(&self, found: &Declaration) -> Option<&'a Declaration> {
        self.analysis.model(&found.uri).and_then(|m| {
            m.declarations
                .iter()
                .find(|d| d.start == found.start && d.path == found.path)
        })
    }
    /// The type of an instance, when it is one of this module's names and the
    /// text declares nothing under that name.
    fn type_of(&self, d: &Declaration) -> Option<&'static str> {
        if !instance_kind(&d.kind) {
            return None;
        }
        let path = plain_path(d.annotation.as_deref()?)?;
        let [name] = path.as_slice() else {
            return None;
        };
        let ty = SHAPES.iter().chain(MADE).find(|known| *known == name)?;
        self.analysis.named(&path, d).is_empty().then_some(*ty)
    }
    /// `Material` or `Light`, when the instance is one and the text declares
    /// nothing under that name.
    fn look_of(&self, d: &Declaration) -> Option<&'static str> {
        if !instance_kind(&d.kind) {
            return None;
        }
        let path = plain_path(d.annotation.as_deref()?)?;
        let [name] = path.as_slice() else {
            return None;
        };
        let ty = LOOKS.iter().find(|known| *known == name)?;
        self.analysis.named(&path, d).is_empty().then_some(*ty)
    }
    /// A field of a look is said once when the look takes no such field.
    fn fields_fit(&mut self, d: &Declaration, ty: &str) {
        let allowed = fields_of(ty);
        for field in self.fields(d) {
            if !allowed.contains(&field.name.as_str()) {
                self.note(format!(
                    "{ty} has no field {}: it takes {}.",
                    field.name,
                    allowed.join(", ")
                ));
            }
        }
    }
    /// A colour that may be left out: `"#c0392b"`.
    fn colour(&mut self, d: &Declaration, field: &str) -> Option<[f64; 3]> {
        let tokens = self.written(d, field)?;
        let read = match tokens.as_slice() {
            [t] if t.kind == "string" => colour_of(&t.text),
            _ => None,
        };
        if read.is_none() {
            self.note(format!(
                "{field} of {} is not a colour like \"#c0392b\".",
                d.name
            ));
        }
        read
    }
    /// The material a solid names in its field `material`, as a place in `materials`.
    fn material(&mut self, d: &Declaration) -> Option<usize> {
        let holder = self.fields(d).into_iter().find(|f| f.name == "material")?;
        let path = holder
            .value
            .as_deref()
            .and_then(|tokens| value_path(tokens).or_else(|| plain_path(tokens)));
        let found = path
            .map(|path| self.analysis.named(&path, holder))
            .unwrap_or_default();
        let named = match found.as_slice() {
            [one] => self
                .held(one)
                .filter(|m| self.look_of(m) == Some("Material")),
            _ => None,
        };
        let Some(m) = named else {
            self.note(format!("material of {} names no Material.", d.name));
            return None;
        };
        if let Some(at) = self
            .materials
            .iter()
            .position(|known| known.start == m.start && known.end == m.end)
        {
            return Some(at);
        }
        self.fields_fit(m, "Material");
        let colour = self.colour(m, "colour");
        let metal = self.or(m, "metal", 0.0).clamp(0.0, 1.0);
        let rough = self.or(m, "rough", 0.5).clamp(0.0, 1.0);
        let glow = self.or(m, "glow", 0.0).max(0.0);
        self.materials.push(Material {
            name: m.name.clone(),
            start: m.start,
            end: m.end,
            colour,
            metal,
            rough,
            glow,
        });
        Some(self.materials.len() - 1)
    }
    /// A light of the text.
    fn light(&mut self, d: &Declaration) -> Light {
        self.fields_fit(d, "Light");
        Light {
            name: d.name.clone(),
            start: d.start,
            end: d.end,
            from: self.place(d),
            colour: self.colour(d, "colour").unwrap_or([1.0; 3]),
            strength: self.or(d, "strength", 1.0).max(0.0),
        }
    }
    /// The values written directly inside an instance.
    fn fields(&self, d: &Declaration) -> Vec<&'a Declaration> {
        self.analysis
            .model(&d.uri)
            .into_iter()
            .flat_map(|m| &m.declarations)
            .filter(|f| f.kind == "value" && f.scope == d.path)
            .collect()
    }
    fn parameters(&self, d: &Declaration) -> Vec<Parameter> {
        let Some(ty) = self.type_of(d) else {
            return vec![];
        };
        self.fields(d)
            .into_iter()
            .filter(|f| fields_of(ty).contains(&f.name.as_str()))
            .filter_map(|f| {
                let tokens = f.value.as_ref()?;
                let value_start = tokens.first()?.start;
                let value_end = tokens.last()?.end;
                let shown: String = tokens.iter().map(|t| t.text.as_str()).collect();
                let number = number_of(&tokens.iter().collect::<Vec<_>>());
                let choices = f
                    .annotation
                    .as_deref()
                    .and_then(|a| self.analysis.finite_values(a, f))
                    .and_then(|c| {
                        c.iter()
                            .map(|s| s.parse::<f64>().ok().filter(|n| n.is_finite()))
                            .collect::<Option<Vec<_>>>()
                    })
                    .unwrap_or_default();
                Some(Parameter {
                    name: f.name.clone(),
                    start: f.start,
                    end: value_end,
                    value_start,
                    value_end,
                    shown,
                    number,
                    constrained: f.annotation.is_some(),
                    choices,
                    bounds: f
                        .annotation
                        .as_deref()
                        .and_then(|a| self.analysis.bounds(a, f)),
                })
            })
            .collect()
    }
    /// What a field holds, with a pointer followed to the value it names.
    fn written(&self, d: &Declaration, field: &str) -> Option<Vec<&'a Token>> {
        let mut holder = *self.fields(d).iter().find(|f| f.name == field)?;
        let mut steps = 0;
        while let Some(path) = holder.value.as_deref().and_then(|tokens| {
            // A bare name or dotted field path is also a reference in a solid,
            // like `radius = sleeve.radius` or `radius = size`. Leave the bare
            // names of the axes alone: `along = y` is a direction, not the
            // field `y` beside it.
            value_path(tokens).or_else(|| {
                plain_path(tokens).filter(
                    |path| !matches!(path.as_slice(), [n] if ["x", "y", "z"].contains(&n.as_str())),
                )
            })
        }) {
            let found = self.analysis.named(&path, holder);
            let [next] = found.as_slice() else { break };
            let Some(next) = self.held(next).filter(|_| steps < 16) else {
                break;
            };
            // A pointer to a solid is a name of it, not a value to read through.
            if next.kind != "value" {
                break;
            }
            holder = next;
            steps += 1;
        }
        Some(
            holder
                .value
                .iter()
                .flatten()
                .filter(|t| t.kind != "newline")
                .collect(),
        )
    }
    fn number(&mut self, d: &Declaration, field: &str) -> Option<f64> {
        let tokens = self.written(d, field)?;
        let read = number_of(&tokens);
        if read.is_none() {
            self.note(format!("{field} of {} is not a number.", d.name));
        }
        read
    }
    /// A length that has to be there and more than nothing.
    fn length(&mut self, d: &Declaration, field: &str) -> Option<f64> {
        if self.written(d, field).is_none() {
            self.note(format!("{} leaves {field} open.", d.name));
            return None;
        }
        let n = self.number(d, field)?;
        if n <= 0.0 {
            self.note(format!("{field} of {} is not more than 0.", d.name));
            return None;
        }
        Some(n)
    }
    /// A number that may be left out.
    fn or(&mut self, d: &Declaration, field: &str, otherwise: f64) -> f64 {
        match self.written(d, field) {
            None => otherwise,
            Some(_) => self.number(d, field).unwrap_or(otherwise),
        }
    }
    fn place(&mut self, d: &Declaration) -> [f64; 3] {
        [
            self.or(d, "x", 0.0),
            self.or(d, "y", 0.0),
            self.or(d, "z", 0.0),
        ]
    }
    /// One of the axes, as a place in a point.
    fn axis(&mut self, d: &Declaration, field: &str, otherwise: usize) -> usize {
        let Some(tokens) = self.written(d, field) else {
            return otherwise;
        };
        match tokens.as_slice() {
            [t] if t.text == "x" => 0,
            [t] if t.text == "y" => 1,
            [t] if t.text == "z" => 2,
            _ => {
                self.note(format!("{field} of {} is not one of x, y, z.", d.name));
                otherwise
            }
        }
    }
    fn count(&mut self, d: &Declaration) -> Option<usize> {
        let n = self.length(d, "count")?;
        if n.fract() != 0.0 || n > COPIES {
            self.note(format!(
                "count of {} is not a whole number up to {COPIES}.",
                d.name
            ));
            return None;
        }
        Some(n as usize)
    }
    fn id(&mut self, d: &Declaration, ty: &str) -> usize {
        if let Some(at) = self
            .sources
            .iter()
            .position(|s| s.start == d.start && s.end == d.end)
        {
            return at;
        }
        self.sources.push(Source {
            name: d.name.clone(),
            ty: ty.to_string(),
            start: d.start,
            end: d.end,
            material: None,
        });
        self.sources.len() - 1
    }
    /// A shape lies along z; `along` lays it along another axis.
    fn laid(&mut self, d: &Declaration, node: Node) -> Node {
        let by = match self.axis(d, "along", 2) {
            0 => [0.0, 90.0, 0.0],
            1 => [-90.0, 0.0, 0.0],
            _ => return node,
        };
        Node::Turn {
            by,
            part: Box::new(node),
        }
    }
    fn placed(&mut self, d: &Declaration, node: Node) -> Node {
        let by = self.place(d);
        if by == [0.0; 3] {
            return node;
        }
        Node::Move {
            by,
            part: Box::new(node),
        }
    }
    fn part(&mut self, d: &Declaration) -> Option<Node> {
        let Some(holder) = self.fields(d).into_iter().find(|f| f.name == "part") else {
            self.note(format!("{} leaves part open.", d.name));
            return None;
        };
        let tokens: Vec<&Token> = holder
            .value
            .iter()
            .flatten()
            .filter(|t| t.kind != "newline")
            .collect();
        self.expression(&tokens, holder)
    }
    /// A solid written as an instance, with the material it names. A shape
    /// wears its own; a solid made from another hands its material to the
    /// shapes in it that name none.
    fn instance(&mut self, d: &'a Declaration, ty: &'static str) -> Option<Node> {
        let node = self.shaped(d, ty);
        let Some(material) = self.material(d) else {
            return node;
        };
        let node = node?;
        let mut ids = vec![];
        ids_of(&node, &mut ids);
        let own = SHAPES.contains(&ty);
        for id in ids {
            let source = &mut self.sources[id];
            if own || source.material.is_none() {
                source.material = Some(material);
            }
        }
        Some(node)
    }
    fn shaped(&mut self, d: &'a Declaration, ty: &'static str) -> Option<Node> {
        let allowed = fields_of(ty);
        for field in self.fields(d) {
            if !allowed.contains(&field.name.as_str()) {
                self.note(format!(
                    "{ty} has no field {}: it takes {}.",
                    field.name,
                    allowed.join(", ")
                ));
            }
        }
        match ty {
            "Box" => {
                let size = [
                    self.length(d, "wide"),
                    self.length(d, "deep"),
                    self.length(d, "high"),
                ];
                let round = self.or(d, "round", 0.0).max(0.0);
                let [Some(wide), Some(deep), Some(high)] = size else {
                    return None;
                };
                let round = round.min(wide.min(deep).min(high) / 2.0);
                let id = self.id(d, ty);
                Some(self.placed(
                    d,
                    Node::Box {
                        id,
                        size: [wide, deep, high],
                        round,
                    },
                ))
            }
            "Cylinder" => {
                let (radius, high) = (self.length(d, "radius"), self.length(d, "high"));
                let round = self.or(d, "round", 0.0).max(0.0);
                let (radius, high) = (radius?, high?);
                let round = round.min(radius.min(high / 2.0));
                let id = self.id(d, ty);
                let node = self.laid(
                    d,
                    Node::Cylinder {
                        id,
                        radius,
                        high,
                        round,
                    },
                );
                Some(self.placed(d, node))
            }
            "Ball" => {
                let radius = self.length(d, "radius")?;
                let id = self.id(d, ty);
                Some(self.placed(d, Node::Ball { id, radius }))
            }
            "Cone" => {
                let (radius, high) = (self.length(d, "radius"), self.length(d, "high"));
                let top = self.or(d, "top", 0.0).max(0.0);
                let (radius, high) = (radius?, high?);
                let id = self.id(d, ty);
                let node = self.laid(
                    d,
                    Node::Cone {
                        id,
                        radius,
                        top,
                        high,
                    },
                );
                Some(self.placed(d, node))
            }
            "Move" => {
                let (part, by) = (self.part(d), self.place(d));
                Some(Node::Move {
                    by,
                    part: Box::new(part?),
                })
            }
            "Turn" => {
                let (part, by) = (self.part(d), self.place(d));
                Some(Node::Turn {
                    by,
                    part: Box::new(part?),
                })
            }
            "Row" => {
                let (part, count, step) = (self.part(d), self.count(d), self.place(d));
                Some(Node::Row {
                    count: count?,
                    step,
                    part: Box::new(part?),
                })
            }
            "Ring" => {
                let (part, count, about) = (self.part(d), self.count(d), self.axis(d, "about", 2));
                Some(Node::Ring {
                    count: count?,
                    about,
                    part: Box::new(part?),
                })
            }
            "Mirror" => {
                let (part, across) = (self.part(d), self.axis(d, "across", 0));
                Some(Node::Mirror {
                    across,
                    part: Box::new(part?),
                })
            }
            _ => None,
        }
    }
    /// The solid a declaration is: a shape, a solid made from another, or a
    /// value that is said with the operators of sets.
    fn declaration(&mut self, d: &'a Declaration) -> Option<Node> {
        let key = (d.uri.clone(), d.start);
        if self.open.contains(&key) {
            self.note(format!("{} is made of itself.", d.name));
            return None;
        }
        self.open.push(key);
        let node = match self.type_of(d) {
            Some(ty) => self.instance(d, ty),
            None if d.kind == "value" && d.value.is_some() => {
                let tokens: Vec<&Token> = d
                    .value
                    .iter()
                    .flatten()
                    .filter(|t| t.kind != "newline")
                    .collect();
                self.expression(&tokens, d)
            }
            None => {
                self.note(format!("{} is no solid.", d.name));
                None
            }
        };
        self.open.pop();
        node
    }
    fn named(&mut self, path: &[String], owner: &Declaration) -> Option<Node> {
        let found = self.analysis.named(path, owner);
        let name = path.join(".");
        match found.as_slice() {
            [] => {
                self.note(format!("Nothing is called {name} here."));
                None
            }
            [one] => match self.held(one) {
                Some(d) => self.declaration(d),
                None => None,
            },
            _ => {
                self.note(format!("More than one thing is called {name} here."));
                None
            }
        }
    }
    /// `a | b`, `a & b`, `a \ b` and brackets over names of solids. `&` and
    /// `\` hold tighter than `|`, as they do for every set of the language.
    fn expression(&mut self, tokens: &[&Token], owner: &Declaration) -> Option<Node> {
        let mut at = 0;
        let node = self.union(tokens, &mut at, owner);
        if at < tokens.len() {
            self.note(format!(
                "{} is not said with names of solids and | & \\ alone.",
                owner.name
            ));
            return None;
        }
        node
    }
    fn union(&mut self, tokens: &[&Token], at: &mut usize, owner: &Declaration) -> Option<Node> {
        let mut parts = vec![self.common(tokens, at, owner)];
        while tokens
            .get(*at)
            .is_some_and(|t| ["|", "∪"].contains(&t.text.as_str()))
        {
            *at += 1;
            parts.push(self.common(tokens, at, owner));
        }
        let mut parts: Vec<Node> = parts.into_iter().collect::<Option<_>>()?;
        Some(if parts.len() == 1 {
            parts.remove(0)
        } else {
            Node::Union { parts }
        })
    }
    fn common(&mut self, tokens: &[&Token], at: &mut usize, owner: &Declaration) -> Option<Node> {
        let mut node = self.primary(tokens, at, owner);
        while let Some(op) = tokens.get(*at).map(|t| t.text.as_str()) {
            let without = op == "\\";
            if !without && !["&", "∩"].contains(&op) {
                break;
            }
            *at += 1;
            let next = self.primary(tokens, at, owner);
            node = match (node, next) {
                (Some(a), Some(b)) if without => Some(Node::Without { parts: vec![a, b] }),
                (Some(a), Some(b)) => Some(Node::Common { parts: vec![a, b] }),
                _ => None,
            };
        }
        node
    }
    fn primary(&mut self, tokens: &[&Token], at: &mut usize, owner: &Declaration) -> Option<Node> {
        let first = tokens.get(*at)?;
        if first.text == "(" {
            *at += 1;
            let node = self.union(tokens, at, owner);
            if tokens.get(*at).is_some_and(|t| t.text == ")") {
                *at += 1;
                return node;
            }
            return None;
        }
        // `-> name` is the name.
        if ["->", "→"].contains(&first.text.as_str()) {
            *at += 1;
        }
        let first = tokens.get(*at)?;
        if first.kind != "id" {
            return None;
        }
        let mut path = vec![first.text.clone()];
        *at += 1;
        while tokens.get(*at).is_some_and(|t| t.text == ".")
            && tokens.get(*at + 1).is_some_and(|t| t.kind == "id")
        {
            path.push(tokens[*at + 1].text.clone());
            *at += 2;
        }
        self.named(&path, owner)
    }
    /// Whether a value says a solid: it is annotated `Solid`, or it is said
    /// with names that are all solids.
    fn says_solid(&self, d: &Declaration, depth: usize) -> bool {
        if depth > 16 {
            return false;
        }
        if self.type_of(d).is_some() {
            return true;
        }
        if d.kind != "value" {
            return false;
        }
        let annotated = d
            .annotation
            .as_deref()
            .and_then(plain_path)
            .is_some_and(|path| path == ["Solid"] && self.analysis.named(&path, d).is_empty());
        if annotated {
            return true;
        }
        if d.annotation.is_some() {
            return false;
        }
        let tokens: Vec<&Token> = d
            .value
            .iter()
            .flatten()
            .filter(|t| t.kind != "newline")
            .collect();
        let mut names = 0;
        let mut i = 0;
        while i < tokens.len() {
            let t = tokens[i];
            if t.kind == "id" {
                let mut path = vec![t.text.clone()];
                while tokens.get(i + 1).is_some_and(|t| t.text == ".")
                    && tokens.get(i + 2).is_some_and(|t| t.kind == "id")
                {
                    path.push(tokens[i + 2].text.clone());
                    i += 2;
                }
                let found = self.analysis.named(&path, d);
                let [one] = found.as_slice() else {
                    return false;
                };
                if !self
                    .held(one)
                    .is_some_and(|one| self.says_solid(one, depth + 1))
                {
                    return false;
                }
                names += 1;
            } else if !["|", "&", "\\", "(", ")", "∪", "∩", "->", "→"].contains(&t.text.as_str())
            {
                return false;
            }
            i += 1;
        }
        names > 0
    }
}

/// Every solid of one file, in the order of the text.
pub fn solids(analysis: &Analysis, uri: &str) -> Solids {
    let Some(model) = analysis.model(uri) else {
        return Solids::default();
    };
    let mut reader = Reader {
        analysis,
        sources: vec![],
        materials: vec![],
        open: vec![],
        notes: vec![],
    };
    let mut found: Vec<&Declaration> = model
        .declarations
        .iter()
        .filter(|d| reader.says_solid(d, 0))
        // A value inside a solid is one of its fields.
        .filter(|d| {
            d.kind != "value"
                || !model
                    .declarations
                    .iter()
                    .any(|owner| owner.path == d.scope && reader.type_of(owner).is_some())
        })
        .collect();
    found.sort_by_key(|d| d.start);
    let mut out = vec![];
    for d in found {
        reader.notes.clear();
        reader.open.clear();
        let tree = reader.declaration(d);
        let around = tree.as_ref().and_then(bounds);
        let mut ids = vec![];
        if let Some(tree) = &tree {
            ids_of(tree, &mut ids);
        }
        if tree.is_some() && around.is_none() {
            reader.note(format!("{} is empty: its parts share nothing.", d.name));
        }
        out.push(Solid {
            name: d.name.clone(),
            path: d.path.join("."),
            start: d.start,
            end: d.end,
            to: model
                .regions
                .iter()
                .filter(|region| region.scope == d.path && region.start >= d.end)
                .map(|region| region.end)
                .chain(d.value.iter().flatten().map(|token| token.end))
                .fold(d.end, usize::max),
            made: reader.type_of(d).unwrap_or("set").to_string(),
            tree,
            low: around.map(|a| a.0),
            high: around.map(|a| a.1),
            ids,
            parameters: reader.parameters(d),
            notes: reader.notes.clone(),
        });
    }
    reader.notes.clear();
    let mut lights = vec![];
    for d in &model.declarations {
        if reader.look_of(d) == Some("Light") {
            lights.push(reader.light(d));
        }
    }
    Solids {
        solids: out,
        sources: reader.sources,
        materials: reader.materials,
        lights,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::analysis::analyze_documents;
    use crate::model::Source as Text;
    use crate::parser::parse_source;

    fn of(text: &str) -> Solids {
        let model = parse_source(Text {
            uri: "file:///a.axiom".into(),
            text: text.into(),
            group: None,
        });
        solids(&analyze_documents(vec![model]), "file:///a.axiom")
    }
    fn named<'a>(found: &'a Solids, name: &str) -> &'a Solid {
        found.solids.iter().find(|s| s.name == name).expect(name)
    }

    const PLATE: &str = "Box plate {\n    wide = 80, deep = 50, high = 6\n}\nCylinder hole {\n    radius = 4\n    high = -> plate.high\n    x = -20.5\n}\n";

    #[test]
    fn a_shape_wears_the_material_it_names_and_a_made_solid_hands_its_own_down() {
        let found = of(
            "Material steel { colour = \"#8a8d91\", metal = 1, rough = 0.3 }\n\
             Material paint { colour = \"#c33\" }\n\
             Light sun { x = 200, y = -100, z = 300, colour = \"#fff4e0\", strength = 2 }\n\
             Box plate { wide = 80, deep = 50, high = 6, material = steel }\n\
             Ball knob { radius = 5 }\n\
             Ball cap { radius = 3, material = steel }\n\
             Move lifted { part = knob | cap, z = 9, material = paint }\n\
             all: Solid = plate | lifted\n",
        );
        assert_eq!(
            found
                .solids
                .iter()
                .map(|s| s.name.as_str())
                .collect::<Vec<_>>(),
            ["plate", "knob", "cap", "lifted", "all"]
        );
        for solid in &found.solids {
            assert!(solid.notes.is_empty(), "{solid:?}");
        }
        let names: Vec<_> = found.materials.iter().map(|m| m.name.as_str()).collect();
        assert_eq!(names, ["steel", "paint"]);
        let steel = &found.materials[0];
        assert_eq!((steel.metal, steel.rough, steel.glow), (1.0, 0.3, 0.0));
        let colour = steel.colour.unwrap();
        assert!((colour[0] - 138.0 / 255.0).abs() < 1e-9);
        assert_eq!(found.materials[1].colour, Some([0.8, 0.2, 0.2]));
        let worn = |name: &str| {
            let source = found.sources.iter().find(|s| s.name == name).unwrap();
            source.material.map(|at| found.materials[at].name.as_str())
        };
        assert_eq!(worn("plate"), Some("steel"));
        // The knob names none and takes the one of what it is made into; the cap keeps its own.
        assert_eq!(worn("knob"), Some("paint"));
        assert_eq!(worn("cap"), Some("steel"));
        assert_eq!(found.lights.len(), 1);
        assert_eq!(found.lights[0].from, [200.0, -100.0, 300.0]);
        assert_eq!(found.lights[0].strength, 2.0);
    }

    #[test]
    fn a_material_that_cannot_be_read_is_a_note_and_the_solid_is_still_drawn() {
        let found = of("Material odd { colour = red, shiny = 1 }\n\
             Box a { wide = 1, deep = 1, high = 1, material = odd }\n\
             Box b { wide = 1, deep = 1, high = 1, material = a }\n\
             Box c { wide = 1, deep = 1, high = 1 }\n");
        let a = named(&found, "a");
        assert!(a.tree.is_some());
        assert!(
            a.notes
                .iter()
                .any(|n| n.contains("Material has no field shiny")),
            "{a:?}"
        );
        assert!(
            a.notes.iter().any(|n| n.contains("is not a colour")),
            "{a:?}"
        );
        assert_eq!(found.materials[0].colour, None);
        let b = named(&found, "b");
        assert!(b.tree.is_some());
        assert_eq!(b.notes, ["material of b names no Material."]);
        assert!(named(&found, "c").notes.is_empty());
        assert_eq!(
            found
                .sources
                .iter()
                .find(|s| s.name == "c")
                .unwrap()
                .material,
            None
        );
    }

    #[test]
    fn solid_fields_follow_a_bare_dotted_path() {
        let found = of(
            "Cylinder sleeve { radius = 14, high = 34, along = y, z = 17 }\n\
                         Cylinder bore { radius = sleeve.radius, high = 40, along = y, z = 17 }\n\
                         bracket: Solid = sleeve \\ bore\n",
        );
        let bore = named(&found, "bore");
        assert!(bore.tree.is_some() && bore.notes.is_empty(), "{bore:?}");
        for (actual, expected) in bore.low.unwrap().into_iter().zip([-14.0, -20.0, 3.0]) {
            assert!((actual - expected).abs() < 1e-9);
        }
        assert!(named(&found, "bracket").tree.is_some());
    }

    #[test]
    fn solid_fields_follow_a_bare_name_but_not_an_axis() {
        let found = of("size = 14\n\
                        Cylinder sleeve { radius = size, high = 34, along = y, y = 5, z = 17 }\n\
                        Cylinder bore { radius = sleeve.radius, high = 40, along = y, z = 17 }\n\
                        bracket: Solid = sleeve \\ bore\n");
        let sleeve = named(&found, "sleeve");
        assert!(
            sleeve.tree.is_some() && sleeve.notes.is_empty(),
            "{sleeve:?}"
        );
        // Laid along y although a field y sits beside `along`: 34 long in y.
        let (low, high) = (sleeve.low.unwrap(), sleeve.high.unwrap());
        assert!((high[1] - low[1] - 34.0).abs() < 1e-9, "{low:?} {high:?}");
        assert!((high[0] - low[0] - 28.0).abs() < 1e-9, "{low:?} {high:?}");
        let bracket = named(&found, "bracket");
        assert!(
            bracket.tree.is_some() && bracket.notes.is_empty(),
            "{bracket:?}"
        );
    }

    #[test]
    fn a_shape_is_an_instance_with_its_sizes_and_stands_where_it_is_placed() {
        let found = of(PLATE);
        assert_eq!(found.solids.len(), 2);
        let plate = named(&found, "plate");
        assert_eq!(plate.made, "Box");
        assert_eq!(
            plate.tree,
            Some(Node::Box {
                id: 0,
                size: [80.0, 50.0, 6.0],
                round: 0.0
            })
        );
        assert_eq!(
            (plate.low, plate.high),
            (Some([-40.0, -25.0, -3.0]), Some([40.0, 25.0, 3.0]))
        );
        // A pointer is followed to the number it names; a place moves the shape.
        let hole = named(&found, "hole");
        assert_eq!(
            hole.tree,
            Some(Node::Move {
                by: [-20.5, 0.0, 0.0],
                part: Box::new(Node::Cylinder {
                    id: 1,
                    radius: 4.0,
                    high: 6.0,
                    round: 0.0
                })
            })
        );
        assert_eq!(hole.low, Some([-24.5, -4.0, -3.0]));
        assert!(found.solids.iter().all(|s| s.notes.is_empty()), "{found:?}");
        assert_eq!(
            found
                .sources
                .iter()
                .map(|s| (s.name.as_str(), s.ty.as_str()))
                .collect::<Vec<_>>(),
            [("plate", "Box"), ("hole", "Cylinder")]
        );
    }

    #[test]
    fn the_operators_of_sets_make_a_solid_from_others() {
        let found = of(&format!(
            "{PLATE}Ball knob {{\n    radius = 5\n    z = 10\n}}\nbracket = plate \\ hole | knob\nshared: Solid = plate & (hole | knob)\n"
        ));
        let bracket = named(&found, "bracket");
        assert_eq!(bracket.made, "set");
        // `\` holds tighter than `|`.
        let Some(Node::Union { parts }) = &bracket.tree else {
            panic!("{bracket:?}")
        };
        assert!(matches!(&parts[0], Node::Without { parts } if parts.len() == 2));
        assert!(matches!(&parts[1], Node::Move { .. }));
        assert_eq!(bracket.ids, [0, 1, 2]);
        assert_eq!(
            (bracket.low, bracket.high),
            (Some([-40.0, -25.0, -3.0]), Some([40.0, 25.0, 15.0]))
        );
        let shared = named(&found, "shared");
        assert!(
            matches!(&shared.tree, Some(Node::Common { .. })),
            "{shared:?}"
        );
        assert!(
            bracket.notes.is_empty() && shared.notes.is_empty(),
            "{found:?}"
        );
        // A value of another kind is no solid, and neither is a set of names.
        let other = of("Tone = {plain, loud}\ntone: Tone = loud\nsize = 3\n");
        assert!(other.solids.is_empty(), "{other:?}");
    }

    #[test]
    fn a_solid_is_made_from_another_by_moving_turning_and_repeating_it() {
        let found = of(&format!(
            "{PLATE}Ring holes {{\n    part = hole\n    count = 4\n}}\nRow posts {{\n    part = hole\n    count = 3\n    y = 10\n}}\nMove lid {{\n    part = plate \\ holes\n    z = 12\n}}\nTurn wall {{\n    part = plate\n    x = 90\n}}\nMirror both {{\n    part = hole\n}}\nCylinder pin {{\n    radius = 2, high = 30, along = x\n}}\n"
        ));
        assert!(found.solids.iter().all(|s| s.notes.is_empty()), "{found:?}");
        let holes = named(&found, "holes");
        assert!(matches!(
            &holes.tree,
            Some(Node::Ring {
                count: 4,
                about: 2,
                ..
            })
        ));
        // Four quarter turns of a hole 20.5 from the middle reach as far on every side.
        let (low, high) = (holes.low.unwrap(), holes.high.unwrap());
        assert!(
            (low[0] + 24.5).abs() < 1e-9 && (high[1] - 24.5).abs() < 1e-9,
            "{holes:?}"
        );
        let posts = named(&found, "posts");
        assert_eq!(posts.high.unwrap()[1], 24.0);
        let lid = named(&found, "lid");
        assert!(
            matches!(&lid.tree, Some(Node::Move { by, part }) if by[2] == 12.0 && matches!(**part, Node::Without { .. }))
        );
        assert_eq!(lid.ids, [0, 1]);
        // A plate turned a quarter about x stands on its edge.
        let wall = named(&found, "wall");
        let (low, high) = (wall.low.unwrap(), wall.high.unwrap());
        assert!(
            (high[2] - 25.0).abs() < 1e-9
                && (high[1] - 3.0).abs() < 1e-9
                && (low[0] + 40.0).abs() < 1e-9,
            "{wall:?}"
        );
        let both = named(&found, "both");
        assert_eq!((both.low.unwrap()[0], both.high.unwrap()[0]), (-24.5, 24.5));
        // Laid along x, a cylinder is as long there as it was high.
        let pin = named(&found, "pin");
        let (low, high) = (pin.low.unwrap(), pin.high.unwrap());
        assert!(
            (high[0] - 15.0).abs() < 1e-9
                && (low[0] + 15.0).abs() < 1e-9
                && (high[2] - 2.0).abs() < 1e-9,
            "{pin:?}"
        );
    }

    #[test]
    fn what_cannot_be_read_is_a_note_and_the_solid_is_not_drawn() {
        let found = of(
            "Box open {\n    wide = 10\n    depth = 4\n}\nBall none {\n    radius = 0\n}\nMove lost {\n    part = nowhere\n}\nRing self {\n    part = self\n    count = 2.5\n}\nBox a {\n    wide = 2, deep = 2, high = 2\n}\nBox b {\n    wide = 2, deep = 2, high = 2\n    x = 9\n}\nnothing = a & b\n",
        );
        let notes = |name: &str| named(&found, name).notes.join(" | ");
        assert_eq!(
            notes("open"),
            "Box has no field depth: it takes wide, deep, high, round, x, y, z, material. | open leaves deep open. | open leaves high open."
        );
        assert_eq!(notes("none"), "radius of none is not more than 0.");
        assert_eq!(notes("lost"), "Nothing is called nowhere here.");
        assert_eq!(
            notes("self"),
            "self is made of itself. | count of self is not a whole number up to 64."
        );
        for name in ["open", "none", "lost", "self"] {
            assert!(named(&found, name).tree.is_none(), "{name}");
        }
        // Two boxes that share nothing: the tree is read, and there is nothing to draw.
        let nothing = named(&found, "nothing");
        assert!(nothing.tree.is_some() && nothing.low.is_none());
        assert_eq!(
            notes("nothing"),
            "nothing is empty: its parts share nothing."
        );
    }

    #[test]
    fn a_text_that_declares_one_of_the_names_keeps_it() {
        let found = of("Row {\n    gap: Number\n}\nRow head {\n    gap = 4\n}\nSolid = {cube, ball}\nshape: Solid = cube\n");
        assert!(found.solids.is_empty(), "{found:?}");
    }
}

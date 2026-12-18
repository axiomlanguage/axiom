#!/usr/bin/env bash
# Byte-for-byte expectations from axiom deltas and axiom deltas --json.
# Run with the native compiler and a disk-backed scratch directory.
set -euo pipefail
if [[ $# != 2 || ! -d $2 ]]; then
    echo "usage: $0 compiler scratch-directory" >&2
    exit 2
fi
compiler=$1
repo=$(cd "$(dirname "$0")/.." && pwd)
dir=$(mktemp -d "$2/axiom-deltas.XXXXXXXX")
export TMPDIR="$dir"
echo "Target comparisons in $dir"
checks=0
compare() {
    local name=$1 file=$2 mode code
    local -a options
    for mode in text json; do
        code=0
        options=()
        if [[ $mode == json ]]; then options=(--json); fi
        ${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" deltas "$file" ${options[@]+"${options[@]}"} \
            > "$dir/$name.$mode.actual" || code=$?
        if [[ $code != 0 ]] || ! diff -u "$dir/$name.$mode" "$dir/$name.$mode.actual"; then
            echo "$name $mode failed with status $code" >&2
            head -c 500 "$dir/$name.$mode.actual" >&2
            exit 1
        fi
        checks=$((checks + 1))
    done
}

# Keep the original example unchanged. JSON spans refer to its exact text.
cat > "$dir/targets.text" <<'OUT'
next   Shipped (Editor)
         serve = built (reached)
         colours: model -> core
         find: missing -> built
         answers: missing -> built
  done   Served
           serve = built (reached)
  next   Colours
           colours: model -> core
  later  Answers, after Colours
           find: missing -> built
           answers: missing -> built
    later  Find
             find: missing -> built
    later  Ask, after Find
             answers: missing -> built
OUT
cat > "$dir/targets.json" <<'JSON'
{"targets":[{"name":"Shipped","path":"Shipped","of":"Editor","start":781,"end":788,"state":"next","steps":[{"field":"serve","from":"built","to":"built","reached":true,"start":795,"end":800},{"field":"colours","from":"model","to":"core","reached":false,"start":810,"end":817},{"field":"find","from":"missing","to":"built","reached":false,"start":826,"end":830},{"field":"answers","from":"missing","to":"built","reached":false,"start":840,"end":847}],"parts":[{"name":"Served","path":"Shipped.Served","of":"Editor","start":993,"end":999,"state":"done","steps":[{"field":"serve","from":"built","to":"built","reached":true,"start":1010,"end":1015}],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]},{"name":"Colours","path":"Shipped.Colours","of":"Editor","start":1041,"end":1048,"state":"next","steps":[{"field":"colours","from":"model","to":"core","reached":false,"start":1059,"end":1066}],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]},{"name":"Answers","path":"Shipped.Answers","of":"Editor","start":1166,"end":1173,"state":"later","steps":[{"field":"find","from":"missing","to":"built","reached":false,"start":1205,"end":1209},{"field":"answers","from":"missing","to":"built","reached":false,"start":1219,"end":1226}],"parts":[{"name":"Find","path":"Shipped.Answers.Find","of":"Editor","start":1250,"end":1254,"state":"later","steps":[{"field":"find","from":"missing","to":"built","reached":false,"start":1269,"end":1273}],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]},{"name":"Ask","path":"Shipped.Answers.Ask","of":"Editor","start":1307,"end":1310,"state":"later","steps":[{"field":"answers","from":"missing","to":"built","reached":false,"start":1347,"end":1354}],"parts":[],"after":["Find"],"gaps":[],"surplus":[],"twice":[]}],"after":["Colours"],"gaps":[],"surplus":[],"twice":[]}],"after":[],"gaps":[],"surplus":[],"twice":[]}]}
JSON
compare targets "$repo/examples/targets.axiom"

# Keep original spellings in output while comparing normalized numbers and names.
cat > "$dir/tokens.ax" <<'AX'
State
now State { n = -1.50, shade = blue, flag = true, p = -> base.x }
target State Show {
    n = - 1.5, shade = "blue", flag = "true"
    p=->base.x
    raw = call(2+3,   4) /* ignore */ * 10
}
AX
cat > "$dir/tokens.text" <<'OUT'
next   Show (State)
         n = - 1.5 (reached)
         shade = "blue" (reached)
         flag: true -> "true"
         p = -> base . x (reached)
         raw: ? -> call ( 2 + 3 , 4 ) * 10
OUT
cat > "$dir/tokens.json" <<'JSON'
{"targets":[{"name":"Show","path":"Show","of":"State","start":85,"end":89,"state":"next","steps":[{"field":"n","from":"- 1.50","to":"- 1.5","reached":true,"start":96,"end":97},{"field":"shade","from":"blue","to":"\"blue\"","reached":true,"start":107,"end":112},{"field":"flag","from":"true","to":"\"true\"","reached":false,"start":123,"end":127},{"field":"p","from":"-> base . x","to":"-> base . x","reached":true,"start":141,"end":142},{"field":"raw","from":null,"to":"call ( 2 + 3 , 4 ) * 10","reached":false,"start":156,"end":159}],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]}]}
JSON
compare tokens "$dir/tokens.ax"

# Sums include descendants. Surplus belongs to the nearest direct part.
cat > "$dir/split.ax" <<'AX'
Plan
now Plan { live = yes }
target Plan Release {
    live = yes, tint = blue, size = small
    Plan Start {
        tint = "blue"
        Plan Hidden { extra = loud }
    }
    Plan Finish {
        tint = blue, size = big
    }
}
AX
cat > "$dir/split.text" <<'OUT'
next   Release (Plan)
         live = yes (reached)
         tint: ? -> blue
         size: ? -> small
         gap: no part gives size = small
         surplus: Start sets extra = loud
         twice: tint = "blue"
  next   Start
           tint: ? -> "blue"
           gap: no part gives tint = "blue"
           surplus: Hidden sets extra = loud
    next   Hidden
             extra: ? -> loud
  next   Finish
           tint: ? -> blue
           size: ? -> big
OUT
cat > "$dir/split.json" <<'JSON'
{"targets":[{"name":"Release","path":"Release","of":"Plan","start":41,"end":48,"state":"next","steps":[{"field":"live","from":"yes","to":"yes","reached":true,"start":55,"end":59},{"field":"tint","from":null,"to":"blue","reached":false,"start":67,"end":71},{"field":"size","from":null,"to":"small","reached":false,"start":80,"end":84}],"parts":[{"name":"Start","path":"Release.Start","of":"Plan","start":102,"end":107,"state":"next","steps":[{"field":"tint","from":null,"to":"\"blue\"","reached":false,"start":118,"end":122}],"parts":[{"name":"Hidden","path":"Release.Start.Hidden","of":"Plan","start":145,"end":151,"state":"next","steps":[{"field":"extra","from":null,"to":"loud","reached":false,"start":154,"end":159}],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]}],"after":[],"gaps":[{"field":"tint","from":null,"to":"\"blue\"","reached":false,"start":118,"end":122}],"surplus":[{"part":"Hidden","field":"extra","to":"loud","start":154,"end":159}],"twice":[]},{"name":"Finish","path":"Release.Finish","of":"Plan","start":184,"end":190,"state":"next","steps":[{"field":"tint","from":null,"to":"blue","reached":false,"start":201,"end":205},{"field":"size","from":null,"to":"big","reached":false,"start":214,"end":218}],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]}],"after":[],"gaps":[{"field":"size","from":null,"to":"small","reached":false,"start":80,"end":84}],"surplus":[{"part":"Start","field":"extra","to":"loud","start":154,"end":159}],"twice":["tint = \"blue\""]}]}
JSON
compare split "$dir/split.ax"

# An unfinished dependency holds open descendants. Completed ones stay done.
cat > "$dir/held.ax" <<'AX'
Job
now Job { stage = one }
target Job First { stage = two }
target Job Second {
    uses First
    Job A { stage = one }
    Job B { stage = two }
}
target Job Last {
    uses Second
    uses First
    stage = one
}
AX
cat > "$dir/held.text" <<'OUT'
next   First (Job)
         stage: one -> two
later  Second (Job), after First
  done   A
           stage = one (reached)
  later  B
           stage: one -> two
done   Last (Job), after Second, First
         stage = one (reached)
OUT
cat > "$dir/held.json" <<'JSON'
{"targets":[{"name":"First","path":"First","of":"Job","start":39,"end":44,"state":"next","steps":[{"field":"stage","from":"one","to":"two","reached":false,"start":47,"end":52}],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]},{"name":"Second","path":"Second","of":"Job","start":72,"end":78,"state":"later","steps":[],"parts":[{"name":"A","path":"Second.A","of":"Job","start":104,"end":105,"state":"done","steps":[{"field":"stage","from":"one","to":"one","reached":true,"start":108,"end":113}],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]},{"name":"B","path":"Second.B","of":"Job","start":130,"end":131,"state":"later","steps":[{"field":"stage","from":"one","to":"two","reached":false,"start":134,"end":139}],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]}],"after":["First"],"gaps":[],"surplus":[],"twice":[]},{"name":"Last","path":"Last","of":"Job","start":161,"end":165,"state":"done","steps":[{"field":"stage","from":"one","to":"one","reached":true,"start":203,"end":208}],"parts":[],"after":["Second","First"],"gaps":[],"surplus":[],"twice":[]}]}
JSON
compare held "$dir/held.ax"

# If every open part waits, so does its parent. An empty leaf remains next.
cat > "$dir/stuck.ax" <<'AX'
Box
target Box Cycle {
    Box Left {
        uses Cycle.Right
        x = 1
    }
    Box Right {
        uses Left
        x = 2
    }
}
target Box Empty {}
AX
cat > "$dir/stuck.text" <<'OUT'
later  Cycle (Box)
  later  Left, after Cycle.Right
           x: ? -> 1
  later  Right, after Left
           x: ? -> 2
next   Empty (Box)
OUT
cat > "$dir/stuck.json" <<'JSON'
{"targets":[{"name":"Cycle","path":"Cycle","of":"Box","start":15,"end":20,"state":"later","steps":[],"parts":[{"name":"Left","path":"Cycle.Left","of":"Box","start":31,"end":35,"state":"later","steps":[{"field":"x","from":null,"to":"1","reached":false,"start":71,"end":72}],"parts":[],"after":["Cycle.Right"],"gaps":[],"surplus":[],"twice":[]},{"name":"Right","path":"Cycle.Right","of":"Box","start":91,"end":96,"state":"later","steps":[{"field":"x","from":null,"to":"2","reached":false,"start":125,"end":126}],"parts":[],"after":["Left"],"gaps":[],"surplus":[],"twice":[]}],"after":[],"gaps":[],"surplus":[],"twice":[]},{"name":"Empty","path":"Empty","of":"Box","start":150,"end":155,"state":"next","steps":[],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]}]}
JSON
compare stuck "$dir/stuck.ax"

# The last equally near now wins. A completed dependency no longer holds.
cat > "$dir/ordered.ax" <<'AX'
Phase
now Phase Early { value = no }
now Phase Latest { value = yes }
target Phase Done { value = yes }
target Phase Build {
    uses Done
    Phase Seed { value = no }
    Phase Next { value = no }
}
AX
cat > "$dir/ordered.text" <<'OUT'
done   Done (Phase)
         value = yes (reached)
next   Build (Phase), after Done
         twice: value = no
  next   Seed
           value: yes -> no
  next   Next
           value: yes -> no
OUT
cat > "$dir/ordered.json" <<'JSON'
{"targets":[{"name":"Done","path":"Done","of":"Phase","start":83,"end":87,"state":"done","steps":[{"field":"value","from":"yes","to":"yes","reached":true,"start":90,"end":95}],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]},{"name":"Build","path":"Build","of":"Phase","start":117,"end":122,"state":"next","steps":[],"parts":[{"name":"Seed","path":"Build.Seed","of":"Phase","start":149,"end":153,"state":"next","steps":[{"field":"value","from":"yes","to":"no","reached":false,"start":156,"end":161}],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]},{"name":"Next","path":"Build.Next","of":"Phase","start":179,"end":183,"state":"next","steps":[{"field":"value","from":"yes","to":"no","reached":false,"start":186,"end":191}],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]}],"after":["Done"],"gaps":[],"surplus":[],"twice":["value = no"]}]}
JSON
compare ordered "$dir/ordered.ax"

# Nested scopes, qualified types and a nested target of another type.
cat > "$dir/nearest.ax" <<'AX'
namespace Model { Part }
Other
now Model.Part { x = 1 }
namespace Plans {
    now Model.Part { x = 2 }
    target Model.Part Ready {
        x = 2
        Other ignored { x = 3 }
        target Model.Part Sub { x = 2 }
        target Other Separate { x = 4 }
    }
}
target Model.Part Root { x = 1 }
AX
cat > "$dir/nearest.text" <<'OUT'
done   Ready (Model.Part)
         x = 2 (reached)
  done   Sub
           x = 2 (reached)
next   Separate (Other)
         x: ? -> 4
done   Root (Model.Part)
         x = 1 (reached)
OUT
cat > "$dir/nearest.json" <<'JSON'
{"targets":[{"name":"Ready","path":"Plans.Ready","of":"Model.Part","start":125,"end":130,"state":"done","steps":[{"field":"x","from":"2","to":"2","reached":true,"start":141,"end":142}],"parts":[{"name":"Sub","path":"Plans.Ready.Sub","of":"Model.Part","start":205,"end":208,"state":"done","steps":[{"field":"x","from":"2","to":"2","reached":true,"start":211,"end":212}],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]}],"after":[],"gaps":[],"surplus":[],"twice":[]},{"name":"Separate","path":"Plans.Ready.Separate","of":"Other","start":240,"end":248,"state":"next","steps":[{"field":"x","from":null,"to":"4","reached":false,"start":251,"end":252}],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]},{"name":"Root","path":"Root","of":"Model.Part","start":285,"end":289,"state":"done","steps":[{"field":"x","from":"1","to":"1","reached":true,"start":292,"end":293}],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]}]}
JSON
compare nearest "$dir/nearest.ax"

# Names omit the quotes. UTF-16 spans include them and count emoji as two units.
cat > "$dir/unicode.ax" <<'AX'
// 🐾 Café
Note
now Note { text = "🌍" }
target Note "Here 🐝" {
    text = "é"
    quote = "a\"b\\c"
}
AX
cat > "$dir/unicode.text" <<'OUT'
next   Here 🐝 (Note)
         text: "🌍" -> "é"
         quote: ? -> "a\"b\\c"
OUT
cat > "$dir/unicode.json" <<'JSON'
{"targets":[{"name":"Here 🐝","path":"Here 🐝","of":"Note","start":53,"end":62,"state":"next","steps":[{"field":"text","from":"\"🌍\"","to":"\"é\"","reached":false,"start":69,"end":73},{"field":"quote","from":null,"to":"\"a\\\"b\\\\c\"","reached":false,"start":84,"end":89}],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]}]}
JSON
compare unicode "$dir/unicode.ax"

# Only the supplied file is read, even when a matching import exists next to it.
printf 'Unknown\n' > "$dir/missing.ax"
cat > "$dir/no-target.ax" <<'AX'
import { Unknown } from "./missing.ax"
target Unknown Hidden { x = 1 }
AX
printf 'No target in %s.\n' "$dir/no-target.ax" > "$dir/no-target.text"
cat > "$dir/no-target.json" <<'JSON'
{"targets":[]}
JSON
compare no-target "$dir/no-target.ax"

# Very long coefficients, powers of ten and JSON escapes compare by
# value. The original source spelling and UTF-16 positions stay visible.
cat > "$dir/keys.ax" <<'AX'
Stage
now Stage { reading = 1000, code = "ok", icon = "🐝", neg = -0, n = 123456789123456789123456789 }
target Stage Expected {
    reading = 1e3
    code = "\u006fk"
    icon = "\ud83d\udc1d"
    neg = +0.00000000000000000
    n = 123456789123456789123456789000e-3
}
AX
cat > "$dir/keys.text" <<'OUT'
done   Expected (Stage)
         reading = 1e3 (reached)
         code = "\u006fk" (reached)
         icon = "\ud83d\udc1d" (reached)
         neg = + 0.00000000000000000 (reached)
         n = 123456789123456789123456789000e-3 (reached)
OUT
cat > "$dir/keys.json" <<'JSON'
{"targets":[{"name":"Expected","path":"Expected","of":"Stage","start":117,"end":125,"state":"done","steps":[{"field":"reading","from":"1000","to":"1e3","reached":true,"start":132,"end":139},{"field":"code","from":"\"ok\"","to":"\"\\u006fk\"","reached":true,"start":150,"end":154},{"field":"icon","from":"\"🐝\"","to":"\"\\ud83d\\udc1d\"","reached":true,"start":171,"end":175},{"field":"neg","from":"- 0","to":"+ 0.00000000000000000","reached":true,"start":197,"end":200},{"field":"n","from":"123456789123456789123456789","to":"123456789123456789123456789000e-3","reached":true,"start":228,"end":229}],"parts":[],"after":[],"gaps":[],"surplus":[],"twice":[]}]}
JSON
compare keys "$dir/keys.ax"

${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" deltas --json - < "$dir/keys.ax" | cmp - "$dir/keys.json"
checks=$((checks + 1))

# Scope paths use packed positions. A complete 6061-row index is valid.
# Add one more row and require a single failure before any JSON output.
awk 'BEGIN {
    for (i=0; i<6057; i++) print "namespace N {"
    print "Phase"
    print "target Phase Task { n = 1 }"
    for (i=0; i<6057; i++) print "}"
}' > "$dir/path.ax"
${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" deltas "$dir/path.ax" --json > "$dir/path.json"
awk 'BEGIN { path = "\"" "path" "\":\"" ; for (i=0; i<6057; i++) path = path "N."; path = path "Task\"" }
     { if (!index($0,path)) exit 1; seen=1 } END { if (!seen) exit 1 }' "$dir/path.json"
checks=$((checks + 1))
printf 'OneMore\n' >> "$dir/path.ax"
status=0
${AXIOM_RUNNER:+"$AXIOM_RUNNER"} "$compiler" deltas "$dir/path.ax" --json > "$dir/limit" || status=$?
[[ "$status" == 1 ]]
printf 'values: declaration index full, check incomplete\n' | cmp - "$dir/limit"
checks=$((checks + 1))
echo "$checks target comparisons passed"

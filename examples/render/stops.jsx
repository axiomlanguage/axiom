// A set whose values can be listed, as a line with one stop per value.
// The editor gives the values as `choices`; `change` takes one of them.
const stop = here => `width:14px;height:14px;padding:0;border-radius:50%;cursor:pointer;border:2px solid var(${here ? "--accent" : "--line"});background:var(${here ? "--accent" : "--ground"})`;

export default function Stops({ value, choices, change }) {
  const at = choices.indexOf(String(value));
  return (
    <div style="padding:8px 0 4px">
      <div style="display:flex;align-items:center">
        {choices.map((choice, i) => (
          <>
            {i > 0 && <span style={`width:44px;height:2px;background:var(${i <= at ? "--accent" : "--line"})`} />}
            <button type="button" title={choice} aria-pressed={i === at} style={stop(i <= at)} onClick={() => change(choice)} />
          </>
        ))}
      </div>
      <div style="margin-top:6px;color:var(--muted)">{at < 0 ? "none of them" : choices[at]}</div>
    </div>
  );
}

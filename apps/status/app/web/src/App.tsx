import type { ReactNode } from "react";
import { EvaLineChart } from "./components/evangelion/line-chart";
import { EvaProgress } from "./components/evangelion/progress";
import { EvaShell } from "./components/evangelion/shell";
import { EvaStatTile } from "./components/evangelion/sync/stat-tile";
import { EvaStatusPlate } from "./components/evangelion/sync/status-plate";
import { clock, duration, gb, level, percent, since, useStatus, type Level, type Status, type Workload } from "./status";

export function App() {
  const { data, offline } = useStatus();
  return (
    <EvaShell theme="original" postProcessing={false}>
      <main className="page">
        {data ? <Page s={data} offline={offline} /> : <p className="loading">{offline ? "Can't reach the status service. Retrying…" : "Loading…"}</p>}
      </main>
    </EvaShell>
  );
}

interface Warning {
  level: Exclude<Level, "ok">;
  title: string;
  text: string;
}

function Page({ s, offline }: { s: Status; offline: boolean }) {
  const { host } = s;
  const mem = percent(host.memUsed, host.memTotal);
  const disk = percent(host.diskUsed, host.diskTotal);
  const levels = {
    cpu: level(host.cpu, 80, 90),
    mem: level(mem, 80, 90),
    disk: level(disk, 80, 90),
    temp: level(host.temp ?? 0, 70, 80), // a Pi 4 slows itself down at 80°C
  };
  const mine = s.apps.filter((a) => !a.system);
  const system = s.apps.filter((a) => a.system);

  const warnings: Warning[] = [];
  if (offline) warnings.push({ level: "alert", title: "Lost contact", text: `Showing the last figures, from ${clock(s.time)}. Retrying.` });
  if (s.clusterError) warnings.push({ level: "alert", title: "Cluster not answering", text: `${s.clusterError} The Pi's own figures are still live.` });
  for (const a of s.apps.filter((a) => !a.up)) {
    warnings.push(
      a.schedule
        ? { level: "warn", title: `${label(a)} failed`, text: `Its last run${a.lastRun ? `, ${since(a.lastRun, s.time)} ago,` : ""} didn't finish. It will try again on schedule.` }
        : { level: "alert", title: `${label(a)} is down`, text: a.want === 0 ? "It has been stopped." : `${a.ready} of ${a.want} copies are ready.` },
    );
  }
  const high = (l: Level, name: string, text: string) => {
    if (l !== "ok") warnings.push({ level: l, title: `${name} is high`, text });
  };
  high(levels.cpu, "CPU", `${host.cpu.toFixed(0)}% in use.`);
  high(levels.mem, "Memory", `${mem.toFixed(0)}% in use.`);
  high(levels.disk, "Disk", `${disk.toFixed(0)}% full.`);
  high(levels.temp, "Temperature", `${host.temp?.toFixed(0)}°C. The Pi slows down at 80°C.`);
  const worst: Level = warnings.some((w) => w.level === "alert") ? "alert" : warnings.length ? "warn" : "ok";

  return (
    <>
      <header className="top">
        <h1>pilab</h1>
        <p className="eu-inline-meta">
          {host.name}
          {host.k3s ? ` / k3s ${host.k3s}` : ""} / updated {new Date(s.time).toLocaleTimeString()}
        </p>
        <EvaStatusPlate tone={worst} labelJp={{ ok: "正常", warn: "注意", alert: "警報" }[worst]} />
      </header>

      {warnings.length > 0 && (
        <section className="warnings" aria-label="Warnings">
          {warnings.map((w) => (
            <div key={w.title} className="eu-alert" data-variant={w.level === "alert" ? "emergency" : undefined} role="alert">
              <div className={w.level === "alert" ? "eu-alert-hazard" : "eu-alert-rail"} />
              <div className="eu-alert-body">
                <div className="eu-alert-head">
                  <span className="eu-alert-title">{w.title}</span>
                </div>
                <p className="eu-alert-desc">{w.text}</p>
              </div>
            </div>
          ))}
        </section>
      )}

      <Section title="The Pi" jp="本体">
        <div className="gauges">
          <Gauge label="CPU" jp="演算" value={host.cpu} level={levels.cpu} caption={`${host.cores} cores`} />
          <Gauge label="Memory" jp="記憶" value={mem} level={levels.mem} caption={`${gb(host.memUsed)} of ${gb(host.memTotal)} GB`} />
          <Gauge label="Disk" jp="保存" value={disk} level={levels.disk} caption={`${gb(host.diskUsed)} of ${gb(host.diskTotal)} GB`} />
          <div className="gauge">
            <EvaStatTile label="Temperature" labelJp="温度" value={host.temp?.toFixed(0) ?? "–"} unit={host.temp === null ? undefined : "°C"} tone={tileTone(levels.temp)} caption={host.temp === null ? "No sensor" : "Slows down at 80°C"} />
          </div>
          <div className="gauge">
            <EvaStatTile label="Uptime" labelJp="稼働" value={duration(host.uptime)} caption="Since last restart" />
          </div>
        </div>
        {s.history.length > 1 ? (
          <EvaLineChart
            title="Last hour"
            titleJp="履歴"
            data={s.history.map((p) => ({ t: clock(p.t), cpu: p.cpu, mem: p.mem }))}
            xKey="t"
            series={[
              { key: "cpu", label: "CPU %", tone: "amber" },
              { key: "mem", label: "Memory %", tone: "mint" },
            ]}
            max={100}
            ticks={5}
            limit={90}
            alarm={["HIGH"]}
            height={220}
            legend
            description={`CPU and memory, ${clock(s.history[0].t)} to ${clock(s.history[s.history.length - 1].t)}`}
            formatY={(v) => v.toFixed(0)}
          />
        ) : (
          <p className="eu-inline-meta note">The chart appears after about a minute and builds up to one hour.</p>
        )}
      </Section>

      {!s.clusterError && (
        <>
          <Section title="Apps" jp="応用">
            <Workloads items={mine} now={s.time} empty="No apps are deployed." />
          </Section>
          <Section title="k3s components" jp="基盤">
            <Workloads items={system} now={s.time} empty="No components found." />
          </Section>
        </>
      )}
    </>
  );
}

function Section({ title, jp, children }: { title: string; jp: string; children: ReactNode }) {
  return (
    <section className="section">
      <h2>
        {title} <span aria-hidden="true">{jp}</span>
      </h2>
      {children}
    </section>
  );
}

const tileTone = (l: Level) => (l === "ok" ? "default" : l);

function Gauge({ label, jp, value, level, caption }: { label: string; jp: string; value: number; level: Level; caption: string }) {
  return (
    <div className="gauge">
      <EvaStatTile label={label} labelJp={jp} value={value.toFixed(0)} unit="%" tone={tileTone(level)} caption={caption} />
      <EvaProgress aria-label={label} value={Math.min(100, value)} size="sm" tone={({ ok: "mint", warn: "amber", alert: "red" } as const)[level]} />
    </div>
  );
}

/** Jobs often have generic names, so show which app they belong to. */
const label = (a: Workload) => (a.name === a.namespace || a.system ? a.name : `${a.namespace} / ${a.name}`);

function Workloads({ items, now, empty }: { items: Workload[]; now: string; empty: string }) {
  if (!items.length) return <p className="eu-inline-meta note">{empty}</p>;
  return (
    <div className="eu-table-wrap">
      <table className="eu-table apps">
        <thead>
          <tr>
            <th>State</th>
            <th>Name</th>
            <th>Version</th>
            <th>Restarts</th>
            <th>Running for</th>
          </tr>
        </thead>
        <tbody>
          {items.map((a) => (
            <tr key={`${a.namespace}/${a.name}/${a.schedule ?? ""}`}>
              <td className="state">
                <State a={a} />
              </td>
              <td className="name">
                {a.ports?.length ? <a href={`http://${window.location.hostname}:${a.ports[0]}`}>{label(a)}</a> : label(a)}
              </td>
              <td data-label="Version">{a.version || "–"}</td>
              {a.schedule ? (
                <td colSpan={2} data-label="Last run">
                  {a.lastRun ? `${since(a.lastRun, now)} ago` : "Not run yet"} <span className="dim">({a.schedule})</span>
                </td>
              ) : (
                <>
                  <td data-label="Restarts">{a.restarts}</td>
                  <td data-label="Running for">{a.since ? since(a.since, now) : "–"}</td>
                </>
              )}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

function State({ a }: { a: Workload }) {
  if (a.schedule) {
    if (!a.lastRun) return <EvaStatusPlate live={false} tone="neutral" label="Waiting" />;
    if (a.lastOk === undefined) return <EvaStatusPlate live={false} tone="neutral" label="Running" />;
    return <EvaStatusPlate live={false} tone={a.lastOk ? "ok" : "warn"} label={a.lastOk ? "OK" : "Failed"} />;
  }
  return <EvaStatusPlate live={false} tone={a.up ? "ok" : "alert"} label={a.up ? "Up" : "Down"} />;
}

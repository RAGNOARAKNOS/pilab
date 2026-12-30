import { useEffect, useState } from "react";

export interface Host {
  name: string;
  k3s: string;
  cpu: number;
  cores: number;
  memUsed: number;
  memTotal: number;
  diskUsed: number;
  diskTotal: number;
  temp: number | null;
  uptime: number;
}

export interface Workload {
  name: string;
  namespace: string;
  system: boolean;
  up: boolean;
  ready: number;
  want: number;
  version: string;
  restarts: number;
  since: string | null;
  ports?: number[];
  schedule?: string;
  lastRun?: string;
  lastOk?: boolean;
}

export interface Status {
  time: string;
  host: Host;
  history: { t: string; cpu: number; mem: number }[];
  apps: Workload[];
  clusterError?: string;
}

const REFRESH_MS = 5000;

/** Polls the server. Keeps the last good data when a request fails. */
export function useStatus(): { data: Status | null; offline: boolean } {
  const [data, setData] = useState<Status | null>(null);
  const [offline, setOffline] = useState(false);
  useEffect(() => {
    let stopped = false;
    let timer = 0;
    const load = async () => {
      if (!document.hidden) {
        try {
          const res = await fetch("/api/status", { signal: AbortSignal.timeout(20000) });
          if (!res.ok) throw new Error(res.statusText);
          const next = (await res.json()) as Status;
          if (!stopped) {
            setData(next);
            setOffline(false);
          }
        } catch {
          if (!stopped) setOffline(true);
        }
      }
      if (!stopped) timer = window.setTimeout(load, REFRESH_MS);
    };
    const onShow = () => {
      if (document.hidden) return;
      window.clearTimeout(timer);
      void load();
    };
    void load();
    document.addEventListener("visibilitychange", onShow);
    return () => {
      stopped = true;
      window.clearTimeout(timer);
      document.removeEventListener("visibilitychange", onShow);
    };
  }, []);
  return { data, offline };
}

export type Level = "ok" | "warn" | "alert";

export const level = (value: number, warn: number, alert: number): Level =>
  value >= alert ? "alert" : value >= warn ? "warn" : "ok";

export const percent = (used: number, total: number) => (total > 0 ? (100 * used) / total : 0);

export const gb = (bytes: number) => {
  const n = bytes / 1024 ** 3;
  return n >= 10 ? n.toFixed(0) : n.toFixed(1);
};

/** A length of time in its two largest units, e.g. "3d 7h". */
export function duration(seconds: number): string {
  const s = Math.max(0, Math.floor(seconds));
  const d = Math.floor(s / 86400), h = Math.floor((s % 86400) / 3600), m = Math.floor((s % 3600) / 60);
  if (d) return `${d}d ${h}h`;
  if (h) return `${h}h ${m}m`;
  return m ? `${m}m` : "under 1m";
}

/** Time since `from`, by the server's clock so a wrong device clock doesn't matter. */
export const since = (from: string, now: string) => duration((Date.parse(now) - Date.parse(from)) / 1000);

export const clock = (iso: string) =>
  new Date(iso).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });

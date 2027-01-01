import { AgentClient } from "./hosts/agent.ts";
import { AppStore } from "./apps/appStore.ts";
import type { config as Config } from "./config.ts";
import { LocalHost, type LocalHostOptions } from "./hosts/localHost.ts";
import { readMachine } from "./hosts/machine.ts";

/** 設定から、この Mac の端末を組み立てる。受付（main.ts）と make join（join.ts）が使う */
export function createLocalHost(config: typeof Config, size: number): LocalHost {
  const { agentPort, agentBinary } = config;
  return new LocalHost({
    name: config.hostName,
    size,
    createAgent: (slot) => new AgentClient(agentPort + slot, agentBinary),
    exclusive: (slot) => `agent-port ${agentPort + slot}`,
    deviceType: config.deviceType,
    deviceSlotOffset: config.deviceSlotOffset,
    app: appToInstall(config),
    bundleId: config.bundleId,
    prepareTimeoutMs: config.prepareSeconds * 1000,
    readMachine,
  });
}

/** APP_PATH があればそれを使う。PR プレビューでは、貸すときに PR ごとのアプリを入れるので、準備では入れない（ADR 0027、0028） */
function appToInstall({ appPath, previews, appStoreDir }: typeof Config): LocalHostOptions["app"] {
  if (appPath) return { path: () => appPath };
  if (previews) return undefined;
  const store = new AppStore(appStoreDir);
  return { path: () => store.current()?.path, watch: (onChange) => store.watch(onChange) };
}

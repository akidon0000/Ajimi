import { EventEmitter } from "node:events";
import type { AgentCommand, AgentEvent, InputEvent } from "@wis/protocol";
import type { AgentHandlers } from "../src/hosts/agent.ts";
import type { PullRequest, PullRequestHost } from "../src/github/pullRequests.ts";

type Prepare = Extract<AgentCommand, { type: "prepare" }>;

/** sim-agent の代わり。送られたものを覚え、返事はテストから注入する */
export class FakeAgent {
  handlers: AgentHandlers = { onEvent() {}, onFrame() {}, onClose() {} };
  sent: (AgentCommand | InputEvent)[] = [];
  closed = 0;
  connectError?: Error;
  private readonly autoPrepare: boolean;
  /** autoPrepare なら、頼まれた準備をすぐに成功で返す */
  constructor(options: { autoPrepare?: boolean } = {}) {
    this.autoPrepare = options.autoPrepare ?? false;
  }
  async connect() {
    if (this.connectError) throw this.connectError;
  }
  send(command: AgentCommand | InputEvent) {
    this.sent.push(command);
    if (this.autoPrepare && command.type === "prepare") setImmediate(() => this.prepared(command));
  }
  close() {
    this.closed++;
  }
  commands(type: string) {
    return this.sent.filter((c) => c.type === type);
  }
  prepares() {
    return this.sent.filter((c): c is Prepare => c.type === "prepare");
  }
  reply(event: AgentEvent) {
    this.handlers.onEvent(event);
  }
  /** 最後に頼まれた準備を、成功（失敗）で返す */
  prepared(request = this.prepares().at(-1)!) {
    this.reply({ type: "prepared", requestId: request.requestId, udid: "u" });
  }
  prepareFailed(message = "だめ") {
    this.reply({ type: "prepareFailed", requestId: this.prepares().at(-1)!.requestId, message });
  }
}

export const tick = () => new Promise((resolve) => setImmediate(resolve));

/** 参加者のブラウザの WebSocket の代わり */
export class FakeViewer extends EventEmitter {
  sent: unknown[] = [];
  bufferedAmount = 0;
  send(data: unknown) {
    this.sent.push(data);
  }
  close() {
    this.emit("close");
  }
  json() {
    return this.sent.filter((d) => typeof d === "string").map((d) => JSON.parse(d as string) as { type: string });
  }
  jpegs() {
    return this.sent.filter((d) => Buffer.isBuffer(d));
  }
  say(message: unknown) {
    this.emit("message", Buffer.from(JSON.stringify(message)), false);
  }
}

/** PR の一覧とコメントだけを持つ、偽物の GitHub */
export function fakeGitHub(options: { open?: () => PullRequest[]; onComment?: (number: number, body: string) => void } = {}): PullRequestHost {
  return {
    listOpen: async () => options.open?.() ?? [],
    comment: async (number, body) => options.onComment?.(number, body),
    reportCheck: async () => {},
    gitToken: async () => undefined,
    onChange: () => () => {},
  };
}

import type { AgentCommand, AgentEvent, InputEvent } from "@wis/protocol";
import type { AgentHandlers } from "../src/agent.ts";

type Prepare = Extract<AgentCommand, { type: "prepare" }>;

/** sim-agent の代わり。送られたものを覚え、返事はテストから注入する */
export class FakeAgent {
  handlers: AgentHandlers = { onEvent() {}, onFrame() {}, onClose() {} };
  sent: (AgentCommand | InputEvent)[] = [];
  closed = 0;
  connectError?: Error;
  async connect() {
    if (this.connectError) throw this.connectError;
  }
  send(command: AgentCommand | InputEvent) {
    this.sent.push(command);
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

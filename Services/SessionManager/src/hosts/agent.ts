import { once } from "node:events";
import { spawn, type ChildProcess } from "node:child_process";
import { existsSync } from "node:fs";
import WebSocket from "ws";
import type { AgentCommand, AgentEvent, InputEvent } from "@wis/protocol";
import { messageOf } from "../shared/errors.ts";
import { parseAgentFrame, type AgentFrame } from "./frames.ts";

export type AgentHandlers = {
  onEvent: (event: AgentEvent) => void;
  onFrame: (frame: AgentFrame) => void;
  onClose: () => void;
};

/** Simulator Agent（Swift）の子プロセスと、そこへの WebSocket。Agent が居なければ起動する。 */
export class AgentClient {
  private child?: ChildProcess;
  private socket?: WebSocket;
  handlers: AgentHandlers = { onEvent() {}, onFrame() {}, onClose() {} };

  private readonly port: number;
  private readonly binary: string;

  constructor(port: number, binary: string) {
    this.port = port;
    this.binary = binary;
  }

  async connect(): Promise<void> {
    if (this.socket?.readyState === WebSocket.OPEN) return;
    await this.ensureProcess();
    await new Promise<void>((resolveOpen, reject) => {
      const socket = new WebSocket(`ws://127.0.0.1:${this.port}`);
      socket.once("open", () => {
        this.socket = socket;
        resolveOpen();
      });
      socket.once("error", reject);
      socket.on("message", (data, isBinary) => {
        if (isBinary) {
          try {
            this.handlers.onFrame(parseAgentFrame(data as Buffer));
          } catch (error) {
            console.warn(`[agent ${this.port}] 読めないバイナリを捨てた: ${messageOf(error)}`);
          }
        } else {
          this.handlers.onEvent(JSON.parse(data.toString()) as AgentEvent);
        }
      });
      socket.on("close", () => {
        // 自分から閉じた接続や、つながらなかった接続の切断は知らせない（次の接続の切断と取り違えるため）
        if (this.socket !== socket) return;
        this.socket = undefined;
        this.handlers.onClose();
      });
    });
  }

  send(command: AgentCommand | InputEvent): void {
    if (this.socket?.readyState === WebSocket.OPEN) this.socket.send(JSON.stringify(command));
  }

  /** 閉じて、起動した Agent を止める。このあと connect すると、新しい Agent を起動する。onClose は呼ばない */
  close(): void {
    const socket = this.socket;
    this.socket = undefined;
    socket?.close();
    this.child?.kill();
  }

  private async ensureProcess(): Promise<void> {
    const stopping = this.child?.killed ? this.child : undefined;
    // 止めている途中の Agent につながないよう、終わるのを待つ
    if (stopping) await once(stopping, "exit");
    if (await this.reachable()) return;
    if (!existsSync(this.binary)) {
      throw new Error(`sim-agent が見つからない: ${this.binary}\n  make agent でビルドしてください`);
    }
    this.child = spawn(this.binary, ["--port", String(this.port)], { stdio: ["ignore", "pipe", "inherit"] });
    this.child.once("exit", () => (this.child = undefined));
    await new Promise<void>((resolveReady, reject) => {
      const timer = setTimeout(() => reject(new Error("sim-agent の起動がタイムアウトした")), 10_000);
      this.child!.stdout!.on("data", (chunk: Buffer) => {
        if (chunk.toString().includes("sim-agent: ws://")) {
          clearTimeout(timer);
          resolveReady();
        }
      });
      this.child!.once("exit", (code) => {
        clearTimeout(timer);
        reject(new Error(`sim-agent が終了した（コード ${code}）`));
      });
    });
  }

  private reachable(): Promise<boolean> {
    return new Promise((resolveReachable) => {
      const probe = new WebSocket(`ws://127.0.0.1:${this.port}`);
      probe.once("open", () => {
        probe.removeAllListeners();
        probe.close();
        resolveReachable(true);
      });
      probe.once("error", () => resolveReachable(false));
    });
  }
}

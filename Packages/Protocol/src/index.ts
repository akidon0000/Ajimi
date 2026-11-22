// ブラウザ・Session Manager・Simulator Agent が共有するメッセージの型。
// 座標は画面の左上を (0, 0)、右下を (1, 1) とする正規化座標。
// Agent 側の実装は Services/SimulatorAgent/Sources/sim-agent/InputInjector.swift。

export type TouchAction = "tap" | "touchStart" | "touchMove" | "touchEnd" | "swipe";

export type TouchEvent = {
  type: "touch";
  action: TouchAction;
  x: number;
  y: number;
  /** swipe のときの終点 */
  x2?: number;
  y2?: number;
  timestamp?: number;
};

export type KeyEvent = { type: "keyDown" | "keyUp"; key: string };
export type TextInputEvent = { type: "textInput"; text: string };
export type ButtonEvent = { type: "button"; name: "home" | "lock" | "volumeUp" | "volumeDown" };

/** ブラウザ → Session Manager → Agent */
export type InputEvent = TouchEvent | KeyEvent | TextInputEvent | ButtonEvent;

/** Session Manager → Agent */
export type AgentCommand =
  | {
      type: "start";
      deviceType?: string;
      appPath?: string;
      bundleId?: string;
      maxLongSide?: number;
      quality?: number;
      fps?: number;
    }
  | { type: "stop"; reset?: boolean }
  | { type: "ping" };

/** Agent → Session Manager（バイナリのメッセージは画面の JPEG 1 枚） */
export type AgentEvent =
  | { type: "status"; state: string; message: string }
  | { type: "ready"; udid: string }
  | { type: "screen"; width: number; height: number }
  | { type: "error"; message: string; fatal?: boolean }
  | { type: "stopped" }
  | { type: "pong" };

/** セッションの状態（設計書 5.1） */
export type SessionState =
  | "CREATED"
  | "STARTING"
  | "READY"
  | "CONNECTED"
  | "DISCONNECTED"
  | "TERMINATED"
  | "FAILED";

/** Session Manager → ブラウザ（テキスト）。画面の JPEG はバイナリで流れる。 */
export type ServerEvent =
  | { type: "session"; state: SessionState; message?: string }
  | { type: "screen"; width: number; height: number }
  | { type: "error"; message: string };

/** 主催者が使う API */
export type CreateSessionRequest = {
  appPath?: string;
  bundleId?: string;
  deviceType?: string;
  /** 秒。0 なら無制限 */
  ttlSeconds?: number;
};

export type SessionInfo = {
  id: string;
  state: SessionState;
  url: string;
  createdAt: string;
  message?: string;
};

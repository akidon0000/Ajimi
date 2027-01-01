import type { ClientSignal, InputEvent } from "@wis/protocol";

/** 参加者のブラウザから、Agent に渡してよい種類 */
const inputTypes = new Set<string>(["touch", "keyDown", "keyUp", "textInput", "button"] satisfies InputEvent["type"][]);

export type ViewerMessage = { kind: "input"; event: InputEvent } | { kind: "signal"; signal: ClientSignal };

/**
 * ブラウザから届いた文字列を、通してよいものだけに絞る。公開 URL からは誰でも送れるので、知らない種類や壊れたものは undefined にする。
 * Agent は端末を消す命令（prepare）なども受けるので、操作は決めた種類だけを通す。
 */
export function parseViewerMessage(text: string): ViewerMessage | undefined {
  let message: Record<string, unknown> | null;
  try {
    message = JSON.parse(text) as Record<string, unknown> | null;
  } catch {
    return undefined;
  }
  if (!message || typeof message.type !== "string") return undefined;
  if (inputTypes.has(message.type)) return { kind: "input", event: message as unknown as InputEvent };
  return isSignal(message) ? { kind: "signal", signal: message as unknown as ClientSignal } : undefined;
}

/** WebRTC の取り決め。ライブラリは不正な値で例外を投げるので、値の型も見る */
function isSignal(message: Record<string, unknown>): boolean {
  switch (message.type) {
    case "rtcStart":
    case "rtcStop":
      return true;
    case "answer":
      return typeof message.sdp === "string";
    case "candidate":
      return typeof message.candidate === "string" && typeof message.mid === "string";
    default:
      return false;
  }
}

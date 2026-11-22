import { forwardRef } from "react";
import type { InputEvent } from "@wis/protocol";

/** 1 回のメッセージは 64KB までなので、長い文字は分けて送る */
export function sendText(send: (event: InputEvent) => void, text: string): void {
  const chunk = 2000;
  for (let i = 0; i < text.length; i += chunk) send({ type: "textInput", text: text.slice(i, i + chunk) });
}

const SPECIAL = new Set(["Backspace", "Enter", "Tab", "Escape", "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight", "Delete"]);

/**
 * 画面の外に置く見えない入力欄。スマホではここにフォーカスするとキーボードが出る。
 * 英数字は textInput で送り、日本語は参加者の端末の IME で確定した文字列だけを送る（ADR 0009）。
 */
export const KeyboardCatcher = forwardRef<HTMLTextAreaElement, { send: (event: InputEvent) => void }>(function KeyboardCatcher({ send }, ref) {
  return (
    <textarea
      ref={ref}
      className="keyboard-catcher"
      autoCapitalize="off"
      autoCorrect="off"
      spellCheck={false}
      aria-label="キーボード入力"
      onKeyDown={(event) => {
        // 変換中のキー（確定の Enter など）は送らない。Safari は isComposing を立てずに keyCode 229 を出す。
        if (event.nativeEvent.isComposing || event.keyCode === 229) return;
        if (SPECIAL.has(event.key)) {
          event.preventDefault();
          send({ type: "keyDown", key: event.key });
          send({ type: "keyUp", key: event.key });
        }
      }}
      onPaste={(event) => {
        // PC のクリップボードの文字を、そのまま端末へ送る
        const text = event.clipboardData.getData("text/plain");
        event.preventDefault();
        if (text) sendText(send, text);
      }}
      onInput={(event) => {
        const target = event.currentTarget;
        const native = event.nativeEvent as globalThis.InputEvent;
        if (native.isComposing) return;
        if (target.value) send({ type: "textInput", text: target.value });
        target.value = "";
      }}
      onCompositionEnd={(event) => {
        const target = event.currentTarget;
        if (event.data) send({ type: "textInput", text: event.data });
        target.value = "";
      }}
    />
  );
});

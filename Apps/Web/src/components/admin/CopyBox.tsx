import { useState } from "react";

/** URL と、コピーするボタン */
export function CopyBox({ text, label }: { text: string; label?: string }) {
  const [copied, setCopied] = useState(false);

  async function copy() {
    try {
      await navigator.clipboard.writeText(text);
      setCopied(true);
      setTimeout(() => setCopied(false), 1500);
    } catch {
      window.prompt("URL をコピーしてください", text);
    }
  }

  return (
    <div className="urlbox">
      <code>{label ? `${label}: ${text}` : text}</code>
      <button onClick={() => void copy()}>{copied ? "コピーした" : "コピー"}</button>
    </div>
  );
}

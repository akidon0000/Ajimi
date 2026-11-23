import type { InputEvent } from "@wis/protocol";

type ButtonName = Extract<InputEvent, { type: "button" }>["name"];

type Props = {
  send: (event: InputEvent) => void;
  /** 端末につながっていないときは、端末のボタンもキーボードも押せない */
  disabled: boolean;
  onKeyboard: () => void;
  onPaste: () => void;
};

/**
 * 画面の下に並べる丸みのあるボタン（ax-simulator の DeviceButtonBar にそろえる）。
 * 左から、ロック、ホーム（端末のボタン）、キーボード、貼り付け（PC 側の操作）。
 * アイコンと名前を両方出す。
 */
export function DeviceButtonBar({ send, disabled, onKeyboard, onPaste }: Props) {
  const press = (name: ButtonName) => send({ type: "button", name });

  return (
    <div className="device-buttons" role="toolbar" aria-label="端末の操作">
      <DeviceButton label="ロック" disabled={disabled} onPress={() => press("lock")} title="サイドボタン（ロック）">
        <LockIcon />
      </DeviceButton>
      <DeviceButton label="ホーム" disabled={disabled} onPress={() => press("home")} title="ホームボタン">
        <HomeIcon />
      </DeviceButton>
      <DeviceButton label="キーボード" disabled={disabled} onPress={onKeyboard} title="キーボードで入力する">
        <KeyboardIcon />
      </DeviceButton>
      <DeviceButton label="貼り付け" disabled={disabled} onPress={onPaste} title="PC のクリップボードの文字を端末へ送る">
        <PasteIcon />
      </DeviceButton>
    </div>
  );
}

function DeviceButton({
  label,
  title,
  disabled,
  onPress,
  children,
}: {
  label: string;
  title: string;
  disabled: boolean;
  onPress: () => void;
  children: React.ReactNode;
}) {
  return (
    <button type="button" className="device-button" disabled={disabled} title={title} aria-label={title} onClick={onPress}>
      {children}
      <span>{label}</span>
    </button>
  );
}

// アイコンは SF Symbols の lock / house / keyboard / doc.on.clipboard に近い線画。塗りつぶしは使わない。

function LockIcon() {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true">
      <rect x="5" y="10.5" width="14" height="10" rx="2.5" />
      <path d="M8 10.5V8a4 4 0 0 1 8 0v2.5" />
    </svg>
  );
}

function HomeIcon() {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true">
      <path d="M3.5 11 12 4l8.5 7" />
      <path d="M5.5 10v9.5h13V10" />
      <path d="M10 19.5v-5h4v5" />
    </svg>
  );
}

function KeyboardIcon() {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true">
      <rect x="2.5" y="6" width="19" height="12" rx="2.5" />
      <path d="M6 10h.01M10 10h.01M14 10h.01M18 10h.01M7 14h10" />
    </svg>
  );
}

function PasteIcon() {
  return (
    <svg viewBox="0 0 24 24" aria-hidden="true">
      <rect x="5.5" y="5" width="13" height="16" rx="2.5" />
      <rect x="9" y="3" width="6" height="4" rx="1" />
      <path d="M9 12.5h6M9 16h6" />
    </svg>
  );
}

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
  /** 端末を消去し、起動とアプリの導入まで済ませる。アプリは起動しない（ADR 0023）。結果は同じ requestId で返る */
  | { type: "prepare"; requestId: string; deviceName: string; deviceType?: string; appPath?: string }
  | {
      type: "start";
      /** 使う端末の名前。省略すると WebIOSSim（ADR 0011） */
      deviceName?: string;
      deviceType?: string;
      appPath?: string;
      bundleId?: string;
      maxLongSide?: number;
      quality?: number;
      fps?: number;
    }
  /** 映像と入力を止める。端末の消去は prepare で行う */
  | { type: "stop" }
  | { type: "ping" }
  /** H.264 を出すか。WebRTC の閲覧者がいる間だけ true（ADR 0020） */
  | { type: "video"; enabled: boolean }
  /** 次のフレームをキーフレームにする。画面が止まっていても、今の画面を 1 枚出す */
  | { type: "keyframe" };

/** Agent → Session Manager（バイナリのメッセージは画面の JPEG 1 枚） */
export type AgentEvent =
  | { type: "status"; state: string; message: string }
  | { type: "ready"; udid: string }
  | { type: "screen"; width: number; height: number }
  | { type: "error"; message: string; fatal?: boolean }
  | { type: "stopped" }
  | { type: "prepared"; requestId: string; udid: string }
  | { type: "prepareFailed"; requestId: string; message: string }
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

/** WebRTC で使う ICE サーバー（ブラウザの RTCIceServer と同じ形） */
export type RtcIceServer = { urls: string[]; username?: string; credential?: string };

/** Session Manager → ブラウザ（テキスト）。画面の JPEG はバイナリで流れる。 */
export type ServerEvent =
  | { type: "session"; state: SessionState; message?: string }
  | { type: "screen"; width: number; height: number }
  | { type: "error"; message: string }
  /** 今月の利用時間の残り。少なくなってから届く（ADR 0043） */
  | { type: "remaining"; seconds: number }
  | { type: "offer"; sdp: string; iceServers: RtcIceServer[] }
  | { type: "candidate"; candidate: string; mid: string }
  /** WebRTC の映像が流れ始めた、または失敗した（JPEG に戻る） */
  | { type: "rtc"; state: "connected" | "failed" };

/** ブラウザ → Session Manager。WebRTC の取り決め。操作の InputEvent とは別に扱う。 */
export type ClientSignal =
  | { type: "rtcStart" }
  | { type: "rtcStop" }
  | { type: "answer"; sdp: string }
  | { type: "candidate"; candidate: string; mid: string };

/** 主催者が使う API */
export type CreateSessionRequest = {
  appPath?: string;
  bundleId?: string;
  deviceType?: string;
  /** 秒。0 なら無制限 */
  ttlSeconds?: number;
};

/** 参加者が使う API（POST /api/join）。端末は 1 接続に 1 台割り当てる（ADR 0011）。 */
export type JoinRequest = {
  /** 前に割り当てられたセッション ID。まだ生きていればそのセッションを返す（再読み込みで別の端末を取らない） */
  resume?: string;
};

export type SessionInfo = {
  id: string;
  state: SessionState;
  url: string;
  createdAt: string;
  message?: string;
  /** 使っている端末（例: mac-mini #1）。管理者の一覧にだけ入る */
  device?: string;
  /** Cloudflare Access でログインした人。管理者の一覧にだけ入る（ADR 0030） */
  user?: string;
};

/**
 * 参加の結果（POST /api/join と GET /api/join/:ticket）。
 * 同時に使える端末が空いていれば session。空いていなければ待機列に入り、waiting（順番と、再確認に使う ticket）。
 */
export type JoinResult =
  | { kind: "session"; session: SessionInfo }
  | { kind: "waiting"; ticket: string; ahead: number };

/** 1 日分の集計。訪問は /api/join に新しく来た回数、セッションは端末を割り当てた回数（ADR 0021） */
export type StatsDay = {
  visits: number;
  uniqueVisitors: number;
  sessions: number;
  uniqueUsers: number;
};

/** GET /api/stats（管理トークンが要る）。total の unique は日別の合計（日をまたぐ重複は除けない） */
export type StatsResponse = {
  total: StatsDay;
  days: (StatsDay & { date: string })[];
};

/** GET /api/usage（管理トークンが要る）。ログインした人ごとの、月の利用時間（ADR 0043）。新しい月が先 */
export type UsageResponse = {
  /** 1 人が 1 か月に使える秒数。無ければ制限なし */
  limitSeconds?: number;
  months: { month: string; users: { user: string; seconds: number; sessions: number }[] }[];
};

/**
 * 端末 1 台の状態（ADR 0023）。貸せるのは AVAILABLE だけ。
 * RESETTING は消去の順番待ち、PREPARING は消去・起動・導入の最中、BROKEN は続けて失敗して止めた端末。
 */
export type SlotState = "PREPARING" | "AVAILABLE" | "IN_USE" | "RESETTING" | "BROKEN";

/** 端末 1 台。GET /api/hosts の slots に入る */
export type SlotInfo = { slot: number; state: SlotState; deviceName: string; since: string; message?: string };

/** 端末を載せる Mac の状態。割り当て先を決めるのに使う（ADR 0024） */
export type MachineStatus = {
  cores: number;
  memoryGB: number;
  /** CPU の使用率（0〜1） */
  cpu: number;
  /** メモリの空き（0〜1） */
  memoryFree: number;
  /** 電池で動いているときの残り（0〜1）。電源につながっていれば無い */
  battery?: number;
};

/** 端末を載せる Mac 1 台（GET /api/hosts。管理トークンが要る） */
export type HostInfo = {
  id: string;
  name: string;
  /** 受付と同じ Mac */
  local: boolean;
  connected: boolean;
  /** 割り当て停止。使用中の人は続けられるが、新しい人には貸さない */
  paused: boolean;
  slots: SlotInfo[];
  machine: MachineStatus;
};

/**
 * 開いている PR 1 件のプレビュー状態（ADR 0028、0039）。
 * waiting: GitHub Actions がまだ始まっていない、building: ビルド中か受け取り中、
 * expired: GitHub の保存期限が切れた、asleep: 置く数の上限を超えたので、開くときに受け取る
 */
export type PrPreviewState = "waiting" | "building" | "ready" | "failed" | "expired" | "asleep";

/** GET /api/prs、GET /api/prs/:number で返す PR 1 件の状態 */
export type PrPreviewInfo = {
  number: number;
  title: string;
  branch: string;
  sha: string;
  updatedAt: string;
  state: PrPreviewState;
  builtSha?: string;
  /** ビルドが消える日時 */
  expiresAt?: string;
  /** GitHub Actions の画面。ビルドし直せる */
  buildUrl?: string;
  error?: string;
};

export type PrListResponse = {
  repo: string;
  previews: PrPreviewInfo[];
};

/** POST /api/prs/:number/open の要求 */
export type PrOpenRequest = {
  /** 前に割り当てられたセッション ID。同じ PR・同じビルドなら再開し、別の PR なら前のセッションを閉じる */
  resume?: string;
};

/** POST /api/prs/:number/open の結果 */
export type PrOpenResult =
  | { kind: "session"; session: SessionInfo; preview: PrPreviewInfo }
  | { kind: "waiting"; ticket: string; ahead: number; preview: PrPreviewInfo }
  | { kind: "building"; preview: PrPreviewInfo }
  | { kind: "expired"; preview: PrPreviewInfo }
  | { kind: "failed"; preview: PrPreviewInfo };

/** POST /api/prs/:number/mac の結果。url は Mac アプリを開く ajimi:// のリンク（1 回だけ、5 分以内に使える。ADR 0032） */
export type MacOpenResult =
  | { kind: "ready"; url: string; preview: PrPreviewInfo }
  | { kind: "building"; preview: PrPreviewInfo }
  | { kind: "expired"; preview: PrPreviewInfo }
  | { kind: "failed"; preview: PrPreviewInfo };

/** GET /api/github/app（管理トークンが要る）。秘密鍵や Webhook Secret は含めない（ADR 0029） */
export type GitHubAppStatus = {
  configured: boolean;
  source?: "env" | "file";
  appId?: number;
  slug?: string;
  name?: string;
  htmlUrl?: string;
  installUrl?: string;
  webhookUrl: string;
  repo?: string;
  /** PR_REPO に対してこの GitHub App がインストール済みか */
  installed?: boolean;
  installationAccount?: string;
  error?: string;
};

/** POST /api/github/manifest の要求と応答（管理トークンが要る） */
export type CreateGitHubManifestRequest = {
  /** Organization 配下に作るときだけ指定する（省略時は個人アカウント） */
  org?: string;
};

export type CreateGitHubManifestResponse = {
  actionUrl: string;
  manifest: string;
};

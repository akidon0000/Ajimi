import { createHash, randomBytes, timingSafeEqual } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";

type Stored = {
  /** 新しい Mac を登録するときに要る。Mac の登録を取り消すと、新しいものに変わる */
  joinToken: string;
  hosts: { id: string; name: string; keyHash: string }[];
  /** 割り当て停止にした Mac の id */
  paused: string[];
};

const newJoinToken = () => randomBytes(24).toString("base64url");
const sha256 = (value: string) => createHash("sha256").update(value).digest();

/** 登録した Mac と、割り当て停止の保存（ADR 0025）。鍵はハッシュだけを持つ */
export class HostRegistry {
  private readonly file?: string;
  private readonly data: Stored;

  /** file を省くとメモリだけ（テスト用） */
  constructor(file?: string) {
    this.file = file;
    // 読めないファイルを作り直すと、登録した Mac を黙って失うので、そのまま失敗させる
    if (file && existsSync(file)) {
      this.data = JSON.parse(readFileSync(file, "utf8")) as Stored;
    } else {
      this.data = { joinToken: newJoinToken(), hosts: [], paused: [] };
      this.save();
    }
  }

  get joinToken(): string {
    return this.data.joinToken;
  }

  list(): { id: string; name: string }[] {
    return this.data.hosts.map(({ id, name }) => ({ id, name }));
  }

  /** 登録済みの鍵なら、その Mac。初めての鍵は、参加用トークンが合っていれば登録する */
  authenticate(key: string, joinToken?: string): { id: string; name: string } | undefined {
    if (!key) return undefined;
    const hash = sha256(key);
    const known = this.data.hosts.find((h) => timingSafeEqual(Buffer.from(h.keyHash, "hex"), hash));
    if (known) return known;
    if (!joinToken || !timingSafeEqual(sha256(joinToken), sha256(this.data.joinToken))) return undefined;
    const host = { id: randomBytes(8).toString("hex"), name: "", keyHash: hash.toString("hex") };
    this.data.hosts.push(host);
    this.save();
    return host;
  }

  rename(id: string, name: string): void {
    const host = this.data.hosts.find((h) => h.id === id);
    if (!host || host.name === name) return;
    host.name = name;
    this.save();
  }

  remove(id: string): boolean {
    const index = this.data.hosts.findIndex((h) => h.id === id);
    if (index < 0) return false;
    this.data.hosts.splice(index, 1);
    // 取り消した Mac が、前のトークンで登録し直せないようにする
    this.data.joinToken = newJoinToken();
    this.data.paused = this.data.paused.filter((p) => p !== id);
    this.save();
    return true;
  }

  isPaused(id: string): boolean {
    return this.data.paused.includes(id);
  }

  setPaused(id: string, paused: boolean): void {
    this.data.paused = this.data.paused.filter((p) => p !== id);
    if (paused) this.data.paused.push(id);
    this.save();
  }

  private save(): void {
    if (!this.file) return;
    mkdirSync(dirname(this.file), { recursive: true });
    const temporary = `${this.file}.tmp`;
    writeFileSync(temporary, JSON.stringify(this.data, null, 2), { mode: 0o600 });
    renameSync(temporary, this.file);
  }
}

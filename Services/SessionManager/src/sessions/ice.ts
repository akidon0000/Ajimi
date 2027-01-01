import type { RtcIceServer } from "@wis/protocol";
import { messageOf } from "../shared/errors.ts";

/** ICE サーバーの一覧を返す。TURN を使うときは、短命の資格情報をここで発行する。 */
export type IceServersProvider = () => Promise<RtcIceServer[]>;

/** Cloudflare の STUN だけ。直接つながれる相手には、これで足りる。 */
export const stunOnly: IceServersProvider = async () => [{ urls: ["stun:stun.cloudflare.com:3478"] }];

/** Cloudflare の TURN。呼ぶたびに、短命の資格情報を発行する。失敗したら STUN だけで続ける。 */
export function cloudflareTurn(options: { keyId: string; apiToken: string; ttlSeconds?: number; fetch?: typeof fetch }): IceServersProvider {
  const doFetch = options.fetch ?? fetch;
  return async () => {
    try {
      const response = await doFetch(`https://rtc.live.cloudflare.com/v1/turn/keys/${options.keyId}/credentials/generate-ice-servers`, {
        method: "POST",
        headers: { Authorization: `Bearer ${options.apiToken}`, "Content-Type": "application/json" },
        body: JSON.stringify({ ttl: options.ttlSeconds ?? 3600 }),
      });
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      const body = (await response.json()) as { iceServers?: RtcIceServer[] };
      if (!body.iceServers?.length) throw new Error("iceServers が空");
      return body.iceServers;
    } catch (error) {
      console.warn(`[webrtc] TURN の資格情報を発行できなかった。STUN だけで続ける: ${messageOf(error)}`);
      return stunOnly();
    }
  };
}

import type { RtcIceServer } from "@wis/protocol";

/** ICE サーバーの一覧を返す。TURN を使うときは、短命の資格情報をここで発行する。 */
export type IceServersProvider = () => Promise<RtcIceServer[]>;

/** Cloudflare の STUN だけ。直接つながれる相手には、これで足りる。 */
export const stunOnly: IceServersProvider = async () => [{ urls: ["stun:stun.cloudflare.com:3478"] }];

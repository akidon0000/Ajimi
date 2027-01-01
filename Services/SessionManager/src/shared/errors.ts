/** 利用者に返すエラー。status は HTTP の状態コード */
export class HttpError extends Error {
  readonly status: number;
  constructor(status: number, message: string) {
    super(message);
    this.status = status;
  }
}

/** 投げられたものから、人に見せる文を取り出す */
export const messageOf = (error: unknown): string => (error instanceof Error ? error.message : String(error));

/** 相手に見せる文。見せるために作ったエラーだけをそのまま出し、ほかはログに残す（ファイルの場所などが入り得るため） */
export function publicMessageOf(error: unknown, where: string): string {
  if (error instanceof HttpError) return error.message;
  console.error(`[${where}] ${messageOf(error)}`);
  return "サーバーで問題が起きました";
}

/** 取得はできたが、ビルドできなかった */
export class BuildError extends Error {
  /** コミットメッセージの件名 */
  readonly subject: string;

  constructor(subject: string, cause: unknown) {
    super(messageOf(cause), { cause });
    this.subject = subject;
  }
}

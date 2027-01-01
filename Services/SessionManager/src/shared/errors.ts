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

/** 取得はできたが、ビルドできなかった */
export class BuildError extends Error {
  /** コミットメッセージの件名 */
  readonly subject: string;

  constructor(subject: string, cause: unknown) {
    super(messageOf(cause), { cause });
    this.subject = subject;
  }
}

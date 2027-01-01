// テストランナーは、子プロセスの標準出力で結果を受け取る。ログが混ざると、まれに結果を読み違えて
// 「Unable to deserialize cloned data」で落ちるので、ログは標準エラーに出す（Node 24.15 で確かめた）。
console.log = console.error;
console.info = console.error;

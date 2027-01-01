// ブラウザの DeviceMotion / DeviceOrientation を、CoreMotion と同じ決まりの値に直す（試作）。
// 端末の軸はどちらも同じ（右が x、上が y、画面の手前が z）。違うのは、加速度の符号（機種による）と単位。

import { closeSync, mkdirSync, openSync, writeSync } from "node:fs";

type Vector = [number, number, number];
type Quaternion = [number, number, number, number];

/** ブラウザから届く 1 回分。角度は度、加速度は m/s²。録画もこの形で残す */
export type BrowserMotion = {
  /** ブラウザの時刻（ms）。間隔を求めるのに使う */
  t: number;
  alpha: number;
  beta: number;
  gamma: number;
  /** event.acceleration（重力を除いたもの） */
  acc: Vector | null;
  /** event.accelerationIncludingGravity */
  accG: Vector | null;
};

/** CoreMotion の値。重力と加速度は g、速さは rad/s */
export type Motion = { gravity: Vector; user: Vector; rate: Vector; quaternion: Quaternion };

const standardGravity = 9.80665;
const radians = (degrees: number) => (degrees * Math.PI) / 180;

/** W3C の alpha、beta、gamma（Z → X → Y の順に回す）から、端末 → 地面の向き */
function orientation(alpha: number, beta: number, gamma: number): Quaternion {
  const [cz, sz] = [Math.cos(radians(alpha) / 2), Math.sin(radians(alpha) / 2)];
  const [cx, sx] = [Math.cos(radians(beta) / 2), Math.sin(radians(beta) / 2)];
  const [cy, sy] = [Math.cos(radians(gamma) / 2), Math.sin(radians(gamma) / 2)];
  return [cz * sx * cy - sz * cx * sy, cz * cx * sy + sz * sx * cy, cz * sx * sy + sz * cx * cy, cz * cx * cy - sz * sx * sy];
}

/** 前の向きから今の向きへ、端末の軸で見てどれだけの速さで回ったか */
function rotationRate(from: Quaternion, to: Quaternion, seconds: number): Vector {
  const [ax, ay, az, aw] = [-from[0], -from[1], -from[2], from[3]];
  const [bx, by, bz, bw] = to;
  let x = aw * bx + ax * bw + ay * bz - az * by;
  let y = aw * by - ax * bz + ay * bw + az * bx;
  let z = aw * bz + ax * by - ay * bx + az * bw;
  const w = aw * bw - ax * bx - ay * by - az * bz;
  if (w < 0) [x, y, z] = [-x, -y, -z];
  const half = Math.hypot(x, y, z);
  if (half < 1e-9) return [0, 0, 0];
  const scale = (2 * Math.atan2(half, Math.abs(w))) / half / seconds;
  return [x * scale, y * scale, z * scale];
}

export function createConverter(): (sample: BrowserMotion) => Motion {
  let last: { t: number; quaternion: Quaternion; rate: Vector } | undefined;
  let sign = 1;
  return (sample) => {
    const quaternion = orientation(sample.alpha, sample.beta, sample.gamma);
    const [x, y, z, w] = quaternion;
    const gravity: Vector = [-2 * (x * z - y * w), -2 * (y * z + x * w), -(1 - 2 * (x * x + y * y))];

    // 加速度の符号は機種で逆になる。向きから分かる重力と同じ側になるほうを選ぶ
    if (sample.accG) {
      const along = gravity[0] * sample.accG[0] + gravity[1] * sample.accG[1] + gravity[2] * sample.accG[2];
      if (Math.abs(along) > standardGravity / 2) sign = Math.sign(along);
    }
    const user = (sample.acc ?? [0, 0, 0]).map((value) => (sign * value) / standardGravity) as Vector;

    // rotationRate は、alpha、beta、gamma がどの軸かがブラウザで違うという話があるので、向きの変化から求める
    const seconds = last ? (sample.t - last.t) / 1000 : 0;
    const rate = !last || seconds > 0.5 ? ([0, 0, 0] as Vector) : seconds > 0 ? rotationRate(last.quaternion, quaternion, seconds) : last.rate;
    last = { t: sample.t, quaternion, rate };
    return { gravity, user, rate, quaternion };
  };
}

export const frameBytes = 128;

/** MotionAgent.m の struct WISFrame と同じ並び */
export function encodeFrame(motion: Motion, sequence: bigint): Buffer {
  const bytes = Buffer.alloc(frameBytes);
  bytes.writeUInt32LE(0x4d534957, 0);
  bytes.writeUInt32LE(1, 4);
  bytes.writeBigUInt64LE(sequence, 8);
  [...motion.gravity, ...motion.user, ...motion.rate, ...motion.quaternion].forEach((value, i) => bytes.writeDoubleLE(value, 16 + i * 8));
  bytes.writeBigUInt64LE(sequence, frameBytes - 8);
  return bytes;
}

/** 端末 1 台分の共有ファイル。dylib が読む */
export class MotionFile {
  private readonly file: number;
  private sequence = 0n;

  constructor(udid: string) {
    mkdirSync("/tmp/wis-motion", { recursive: true, mode: 0o700 });
    this.file = openSync(`/tmp/wis-motion/${udid}.bin`, "w+", 0o600);
    // アプリの起動より先に置いておく。机に置いた状態から始める
    this.write({ gravity: [0, 0, -1], user: [0, 0, 0], rate: [0, 0, 0], quaternion: [0, 0, 0, 1] });
  }

  write(motion: Motion): void {
    writeSync(this.file, encodeFrame(motion, ++this.sequence), 0, frameBytes, 0);
  }

  close(): void {
    closeSync(this.file);
  }
}

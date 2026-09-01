#!/usr/bin/env python3
"""FanCtrl 写路径验证脚本（需 daemon 以 root 运行后执行）。

用法:
  sudo ./install.sh        # 先安装 root daemon
  python3 scripts/verify-fan-control.py

脚本会依次：
  1. 读取当前状态（温度/风扇）
  2. 切到手动模式 2200 RPM → 等实际转速跟上
  3. 切到满速 → 确认目标 = 风扇最大转速
  4. 切到 60% → 确认目标 = 最大转速的 60%
  5. 切回系统自动
每步都会回读 daemon 状态校验。
"""
import json
import os
import socket
import sys
import time

SOCKET = "/var/run/fanctrl/fanctrl.sock"
failures = []


def req(msg, timeout=5.0):
    if not os.path.exists(SOCKET):
        raise RuntimeError(f"未找到 daemon socket {SOCKET}（先执行 sudo ./install.sh）")
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(timeout)
    try:
        s.connect(SOCKET)
        s.sendall((json.dumps(msg) + "\n").encode())
        buf = b""
        deadline = time.time() + timeout
        while b"\n" not in buf and time.time() < deadline:
            chunk = s.recv(65536)
            if not chunk:
                break
            buf += chunk
        if b"\n" not in buf:
            raise RuntimeError("daemon 无响应")
        return json.loads(buf.split(b"\n")[0])
    finally:
        s.close()


def check(name, cond, detail=""):
    mark = "✅" if cond else "❌"
    print(f"  {mark} {name}{(' — ' + detail) if detail else ''}")
    if not cond:
        failures.append(name)


def wait_fan_actual(target_rpm, tolerance=150, timeout=15):
    """轮询实际转速直到接近目标（风扇有惯性，需数秒）或超时。返回 (是否到位, 实际转速)。"""
    actual = None
    t0 = time.time()
    while time.time() - t0 < timeout:
        st = req({"cmd": "get_status"})["status"]
        if st["fans"]:
            actual = st["fans"][0]["actual"]
            if abs(actual - target_rpm) <= tolerance:
                return True, actual
        time.sleep(1)
    return False, actual


def main():
    print("== FanCtrl 写路径验证 ==")

    st = req({"cmd": "get_status"})["status"]
    print(f"daemon: v{st['version']} readOnly={st['readOnly']} canWrite={st['canWrite']}")
    check("daemon 可写", st["canWrite"] is True,
          "canWrite=false 说明 daemon 没有 root 权限或机型不支持写入")
    print(f"  最高温度 {st['hottest']:.1f}°C，风扇："
          + ", ".join(f"{f['index']}# {int(f['actual'])} RPM" for f in st["fans"]))

    p = st["policy"]
    baseline = st["fans"][0]["actual"] if st["fans"] else 0

    # 1. 手动模式
    p["mode"] = "manual"
    p["manualTarget"] = 2200
    r = req({"cmd": "set_policy", "policy": p})["status"]
    check("切手动模式", r["mode"] == "manual", f"mode={r['mode']}")
    ok, actual = wait_fan_actual(2200)
    check("实际转速达到手动目标 ~2200",
          ok,
          f"实际 {int(actual) if actual else '?'} / 目标 2200 RPM（基线 {int(baseline)} RPM）")

    # 2. 满速
    p["mode"] = "max"
    r = req({"cmd": "set_policy", "policy": p})["status"]
    check("切满速", r["mode"] == "max")
    time.sleep(2)
    st = req({"cmd": "get_status"})["status"]
    targets = [int(f["target"]) for f in st["fans"]]
    maxes = [int(f["max"]) for f in st["fans"]]
    check("满速目标 = 各风扇最大转速", targets == maxes, f"目标 {targets} / 最大 {maxes}")

    # 3. 60%
    p["mode"] = "percent60"
    r = req({"cmd": "set_policy", "policy": p})["status"]
    check("切 60%", r["mode"] == "percent60")
    time.sleep(2)
    st = req({"cmd": "get_status"})["status"]
    targets = [int(f["target"]) for f in st["fans"]]
    expect = [int(f["max"] * 0.6) for f in st["fans"]]
    check("60% 目标 = 各风扇最大转速的 60%",
          all(abs(t - e) <= 5 for t, e in zip(targets, expect)),
          f"目标 {targets} / 期望 {expect}")

    # 4. 交还系统自动
    p["mode"] = "auto"
    r = req({"cmd": "set_policy", "policy": p})["status"]
    check("切回系统自动", r["mode"] == "auto", f"mode={r['mode']}")
    time.sleep(2)
    st = req({"cmd": "get_status"})["status"]
    print(f"  已交还系统控制：目标转速 {[int(f['target']) for f in st['fans']]} RPM")

    print()
    if failures:
        print("❌ 验证未通过：" + "、".join(failures))
        sys.exit(1)
    print("✅ 全部通过：手动 / 满速 / 60% 均可用，自动交还正常")


if __name__ == "__main__":
    main()

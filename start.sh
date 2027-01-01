#!/bin/bash
# Two Pyroclast engines side by side, one per graphics card: ./start.sh [start|stop|status|restart].
# Each engine is budgeted by hand (--ram, --park) so the two fit in the RAM; the word table then stays on
# the SSD, which is what two engines in the RAM leave. The engines go on after this script ends; stop them
# with ./start.sh stop. By default both answer on this PC and on the network (--lan on): anyone in the
# network can then use the models, without a password unless KEY is set. LAN=off keeps them on this PC.
# Defaults are for this PC; the environment changes them:
#   MODEL PLE BIN GPU_A GPU_B PORT_A PORT_B RAM PARK CTX LAN KEY
# Logs and pid files live in logs/. This does not use tools/start.py: that one ends every other engine when
# it starts one, which is what two side by side are for.
set -u
cd "$(dirname "$0")"

MODEL="${MODEL:-$HOME/.lmstudio/models/unsloth/Qwen4-35B-A3B-GGUF}"
PLE="${PLE:-$MODEL/Qwen4-35B-A3B-UD-Q4_K_XL-00002-of-00002.gguf}"
BIN="${BIN:-./target/release/pyroclast}"
GPU_A="${GPU_A:-0}" GPU_B="${GPU_B:-1}"
PORT_A="${PORT_A:-8083}" PORT_B="${PORT_B:-8084}"
RAM="${RAM:-24}" PARK="${PARK:-2}" CTX="${CTX:-380928}"
LAN="${LAN:-on}" KEY="${KEY:-}"

mkdir -p logs
PID_A=logs/engine-a.pid PID_B=logs/engine-b.pid
LOG_A=logs/engine-a.log LOG_B=logs/engine-b.log

alive() { [ -f "$1" ] && kill -0 "$(cat "$1")" 2>/dev/null; }

wait_ready() { # pid log name
  local i=0
  while [ "$i" -lt 300 ]; do
    grep -q "ready after" "$2" 2>/dev/null && { echo "  $3 ready after ${i} s"; return 0; }
    grep -q "panic" "$2" 2>/dev/null && break
    kill -0 "$1" 2>/dev/null || break
    sleep 1; i=$((i + 1))
  done
  echo "  $3 did not come up; the last lines of $2:" >&2
  tail -12 "$2" >&2
  return 1
}

start_one() { # gpu port log pidfile name
  local gpu=$1 port=$2 log=$3 pidf=$4 name=$5
  local args=(serve --model "$MODEL" --gpu "$gpu" --port "$port" --ram "$RAM" --park "$PARK" --ctx "$CTX" --learn off)
  [ "$LAN" = on ] && args+=(--lan on)
  [ -n "$KEY" ] && args+=(--api-key "$KEY")
  [ -f "$PLE" ] && args+=(--ple "$PLE")
  : > "$log"
  nohup "$BIN" "${args[@]}" > "$log" 2>&1 &
  echo $! > "$pidf"
  echo "$name: card $gpu, port $port, pid $(cat "$pidf"), log $log"
  wait_ready "$(cat "$pidf")" "$log" "$name"
}

stop_one() { # pidfile name
  local pidf=$1 name=$2 pid
  if ! alive "$pidf"; then echo "$name: not running"; rm -f "$pidf"; return 0; fi
  pid=$(cat "$pidf")
  kill "$pid" 2>/dev/null
  for _ in $(seq 1 20); do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
  kill -9 "$pid" 2>/dev/null
  rm -f "$pidf"
  echo "$name: stopped (pid $pid)"
}

case "${1:-start}" in
start)
  alive "$PID_A" && { echo "engine A is already running (pid $(cat "$PID_A")); run ./start.sh stop first"; exit 1; }
  alive "$PID_B" && { echo "engine B is already running (pid $(cat "$PID_B")); run ./start.sh stop first"; exit 1; }
  [ -x "$BIN" ] || { echo "no $BIN; build it first: cargo build --release" >&2; exit 1; }
  [ -d "$MODEL" ] || { echo "no model folder at $MODEL; set MODEL=..." >&2; exit 1; }
  echo "two engines, each with --ram $RAM --park $PARK --ctx $CTX --learn off"
  start_one "$GPU_A" "$PORT_A" "$LOG_A" "$PID_A" A || exit 1
  start_one "$GPU_B" "$PORT_B" "$LOG_B" "$PID_B" B || { stop_one "$PID_A" A; exit 1; }
  echo
  echo "both are up:  A http://127.0.0.1:$PORT_A/v1 (card $GPU_A)   B http://127.0.0.1:$PORT_B/v1 (card $GPU_B)"
  [ "$LAN" = on ] && echo "other devices reach them on this PC's own addresses, ports $PORT_A and $PORT_B$([ -n "$KEY" ] && echo ", with the key")"
  echo "stop them with ./start.sh stop"
  ;;
stop)
  stop_one "$PID_A" A
  stop_one "$PID_B" B
  ;;
status)
  alive "$PID_A" && echo "A: running (pid $(cat "$PID_A")) — http://127.0.0.1:$PORT_A/v1, card $GPU_A" || echo "A: not running"
  alive "$PID_B" && echo "B: running (pid $(cat "$PID_B")) — http://127.0.0.1:$PORT_B/v1, card $GPU_B" || echo "B: not running"
  ;;
restart)
  "$0" stop
  "$0" start
  ;;
*)
  echo "usage: $0 [start|stop|status|restart]" >&2
  exit 1
  ;;
esac

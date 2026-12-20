#!/usr/bin/env bash
# Simulate every testbench of tb_vX/ against rtl_vX with ModelSim.
# Usage: ./run_tests.sh [v1|v2]    (both versions by default)
# Full simulation logs are written to logs/<version>/<testbench>.log

SUB_DIR=$(cd "$(dirname "$0")" && pwd)
VERSIONS=${1:-"v1 v2"}

for v in $VERSIONS; do
  rtl="$SUB_DIR/rtl_$v"
  logs="$SUB_DIR/logs/$v"
  work=$(mktemp -d)
  mkdir -p "$logs"
  echo "=================== $v ==================="

  # imem loads MyProgram_Pipelined.hex from the simulation directory
  cp "$rtl/MyProgram_Pipelined.hex" "$work/"
  cd "$work" || exit 1
  vlib work > /dev/null
  if ! vlog -sv -quiet "$rtl/fpu_pkg.sv" $(ls "$rtl"/*.sv | grep -v '/fpu_pkg.sv$') > "$logs/compile_rtl.log" 2>&1; then
    echo "  RTL compile failed, see $logs/compile_rtl.log"
    continue
  fi

  for tb in "$SUB_DIR/tb_$v"/tb_*.sv; do
    name=$(basename "$tb" .sv)
    log="$logs/$name.log"
    if ! vlog -sv -quiet "$tb" > "$log" 2>&1; then
      printf "  %-16s COMPILE ERROR, see %s\n" "$name" "$log"
      continue
    fi
    vsim -c -quiet "$name" -do "run -all; quit -f" >> "$log" 2>&1
    summary=$(grep -E 'PASS:|FAIL:|results passed|TOUT EST OK|ERREURS|\*\* Error|\*\* Fatal' "$log" | head -1 | sed 's/^# //')
    printf "  %-16s %s\n" "$name" "${summary:-done (no self-check, see log)}"
    # testbenches without a self-check print their results
    [ -z "$summary" ] && grep -E '^# (resultat|1 \+ 2)' "$log" | sed 's/^# /      /'
  done
  cd "$SUB_DIR" && rm -rf "$work"
done

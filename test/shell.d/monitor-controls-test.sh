#!/bin/bash

set -euo pipefail

source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/base-test.sh"

test_tmp=$(mktemp -d)
trap 'rm -rf "$test_tmp"' EXIT
mock_bin="$test_tmp/bin"
call_log="$test_tmp/calls"
bus_file="$test_tmp/runtime/omarchy-brightness-display-ddc/DP-1.bus"
mkdir -p "$mock_bin" "${bus_file%/*}"

# A display that isn't reached over DDC: the read leaves no bus behind.
cat >"$mock_bin/omarchy-brightness-display" <<'SH'
#!/bin/bash
echo 42
SH

cat >"$mock_bin/ddcutil" <<'SH'
#!/bin/bash
printf 'ddcutil %s\n' "$*" >>"$CALL_LOG"
if [[ $* == *" capabilities "* ]]; then
  printf 'Unparsed capabilities string: %s\n' "$CAPABILITIES"
elif [[ $* == *" getvcp "* ]]; then
  printf '%s\n' "$READINGS"
fi
SH
chmod +x "$mock_bin"/*

controls() {
  : >"$call_log"
  CALL_LOG="$call_log" XDG_RUNTIME_DIR="$test_tmp/runtime" PATH="$mock_bin:$ROOT/bin:$PATH" \
    bash "$ROOT/bin/omarchy-monitor-controls" "$@" 2>/dev/null
}

export CAPABILITIES='(prot(monitor)cmds(01 02 12)vcp(02 08 10 12 14(05 08 0B) 16 60(1B 11 12 ) 62 D6(01 04 05) DC(00 03 ))mccs_ver(2.1))'
export READINGS='VCP 12 C 75 100
VCP 14 SNC x0B
VCP 16 ERR
VCP 60 CNC x00 x03 x00 x12
VCP 62 C 0 0
VCP DC SNC x00'

controls DP-1 && fail "monitor controls refuses a display without DDC"
[[ ! -s $call_log ]] || fail "monitor controls sends nothing to a display without DDC" "$(<"$call_log")"
pass "monitor controls leaves a display without DDC alone"

echo "7 100 0" >"$bus_file"
expected='[{"id":"contrast","type":"range","value":75,"max":100},{"id":"preset","type":"choice","value":"0b","options":["05","08","0b"]},{"id":"mode","type":"choice","value":"00","options":["00","03"]},{"id":"input","type":"choice","value":"12","options":["11","12","1b"]},{"id":"reset","type":"action"}]'
actual=$(controls DP-1)
[[ $actual == "$expected" ]] || fail "monitor controls lists what the display offers and can be read" "actual: $actual"
pass "monitor controls lists what the display offers and can be read"

actual=$(controls DP-1 contrast)
[[ $actual == '[{"id":"contrast","type":"range","value":75,"max":100}]' ]] || fail "monitor controls reads one control" "actual: $actual"
grep -q 'getvcp 12 --brief$' "$call_log" || fail "monitor controls asks the display for that control alone" "$(<"$call_log")"
pass "monitor controls reads one control alone"

# Some displays write the string without a space in it.
CAPABILITIES='(vcp(0208101214(05080B)1660(1B1112)62D6(010405)DC(0003))mccs_ver(2.1))'
actual=$(controls DP-1)
[[ $actual == "$expected" ]] || fail "monitor controls reads an unspaced capabilities string" "actual: $actual"
pass "monitor controls reads an unspaced capabilities string"

controls DP-1 input 1b
grep -q 'bus 7 .*setvcp 60 0x1b$' "$call_log" || fail "monitor controls sets a choice by its code" "$(<"$call_log")"
controls DP-1 contrast 080
grep -q 'setvcp 12 80$' "$call_log" || fail "monitor controls sets a range as decimal" "$(<"$call_log")"
pass "monitor controls sets a control on the display's bus"

for bad in "power 05" "input 5" "contrast -1" "reset 2"; do
  read -r name value <<<"$bad"
  controls DP-1 "$name" "$value" && fail "monitor controls refuses $bad"
  [[ ! -s $call_log ]] || fail "monitor controls sends nothing for $bad" "$(<"$call_log")"
done
pass "monitor controls refuses controls and values it doesn't offer"

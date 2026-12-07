#!/bin/bash
# jvm-flag.sh <container> [port] - did the Base64 intrinsic's flag reach the game's own JVM?
#
# Java4Shell (CVE-2026-114938): a bug in HotSpot's C2 Base64 intrinsic, hit on
# a CPU with AVX-512 VBMI. The game runs on the JRE Steam installs (jre64), so
# a newer image does not change it; tools/start.sh hands the JVM
# JAVA_TOOL_OPTIONS=-XX:-UseBASE64Intrinsics. The flag in the container's
# environment proves nothing: a launcher that goes through `su -` resets it.
# This looks at the process that owns the game's UDP port, the JVM itself:
#
#   its environment    /proc/<pid>/environ holds the flag
#   its JRE's verdict  the game's own java, started with that environment,
#                      reports UseBASE64Intrinsics = false {environment}
#   its log            "Picked up JAVA_TOOL_OPTIONS", which the JVM prints on
#                      stderr; said when it is there and when it is not (the
#                      launcher may not pass stderr on), and never fails the run
#
# Run it on the real server, after it answers its health check. It runs as the
# game's user: a process is read only by its own user in this container.
# exit 0 the first two hold, 1 one does not, 2 the JVM was not found.
set -uo pipefail
cid="${1:?usage: jvm-flag.sh <container> [port]}"
port="${2:-16261}"
here="$(dirname "$0")"
flag='-XX:-UseBASE64Intrinsics'
bad=0
owners="$(docker exec -u steam -i "$cid" sh -s "$port" < "$here/fixtures/port-owner.sh" 2>&1)" \
  || { echo "jvm-flag: the JVM was not found: $owners"; exit 2; }
pid="$(awk 'NR==1 { print $1 }' <<<"$owners")"
echo "jvm-flag: the process on UDP $port: $(head -1 <<<"$owners")"
env_value="$(docker exec -u steam "$cid" sh -c 'tr "\0" "\n" < /proc/$1/environ | sed -n "s/^JAVA_TOOL_OPTIONS=//p"' _ "$pid" 2>/dev/null)"
if [[ " $env_value " == *" $flag "* ]]; then
  echo "jvm-flag: PASS its environment holds JAVA_TOOL_OPTIONS with $flag"
else
  echo "jvm-flag: FAIL its environment has JAVA_TOOL_OPTIONS=${env_value:-<unset>}"; bad=1
fi
if docker logs "$cid" 2>&1 | grep -q 'Picked up JAVA_TOOL_OPTIONS' \
   || docker exec -u steam "$cid" grep -qs 'Picked up JAVA_TOOL_OPTIONS' /home/steam/Zomboid/server-console.txt; then
  echo "jvm-flag: PASS the JVM logged \"Picked up JAVA_TOOL_OPTIONS\""
else
  echo "jvm-flag: NOTE no \"Picked up JAVA_TOOL_OPTIONS\" in docker's logs or the console log (the launcher may not pass the JVM's stderr on)"
fi
# The value goes to docker in its environment and the option names only the
# variable: a value on the command line is readable by every user with ps.
verdict="$(JAVA_TOOL_OPTIONS="$env_value" docker exec -u steam -e JAVA_TOOL_OPTIONS "$cid" sh -c 'j=$(ls /home/steam/pz-dedicated/jre64/bin/java 2>/dev/null); [ -n "$j" ] || exit 3; "$j" -XX:+PrintFlagsFinal -version 2>/dev/null | grep UseBASE64Intrinsics' 2>&1)"
if grep -Eq 'UseBASE64Intrinsics[[:space:]]*=[[:space:]]*false[[:space:]].*\{environment\}' <<<"$verdict"; then
  echo "jvm-flag: PASS the game's java reports UseBASE64Intrinsics = false {environment}"
else
  echo "jvm-flag: FAIL the game's java reports: ${verdict:-nothing}"; bad=1
fi
exit "$bad"

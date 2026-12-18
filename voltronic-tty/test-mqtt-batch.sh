#!/bin/bash
# Run only in a disposable, network-isolated test image with mosquitto installed.
set -euo pipefail
[[ ${VOLTRONIC_TEST_CONTAINER:-} == 1 && ( -f /run/.containerenv || -f /.dockerenv ) ]] || {
    echo "Refusing to run outside a designated disposable test container" >&2
    exit 1
}
work=$(mktemp -d)
config=/etc/inverter/mqtt.json
poller=/opt/inverter-cli/bin/inverter_poller
broker_pid=""
subscriber_pid=""
cleanup() {
    rc=$?
    trap - EXIT HUP INT TERM
    if [[ -n "$subscriber_pid" ]]; then kill "$subscriber_pid" 2>/dev/null || :; wait "$subscriber_pid" 2>/dev/null || :; fi
    if [[ -n "$broker_pid" ]]; then kill "$broker_pid" 2>/dev/null || :; wait "$broker_pid" 2>/dev/null || :; fi
    if [[ -f "$work/config.original" ]]; then mv "$work/config.original" "$config" || rc=1; fi
    if [[ -f "$work/poller.original" ]]; then mv "$work/poller.original" "$poller" || rc=1; fi
    rm -rf -- "$work" || rc=1
    exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
chmod 755 "$work"
cp -p "$config" "$work/config.original"
mv "$poller" "$work/poller.original"
mosquitto_passwd -b -c "$work/passwords" test-user test-only-password
chmod 644 "$work/passwords"
cat > "$work/broker.conf" <<CONF
listener 18883 127.0.0.1
allow_anonymous false
password_file $work/passwords
log_dest stdout
log_type all
persistence false
CONF
mosquitto -c "$work/broker.conf" >"$work/broker.log" 2>&1 &
broker_pid=$!
broker_args=(-h 127.0.0.1 -p 18883 -u test-user -P test-only-password)
for i in {1..30}; do
    if mosquitto_pub "${broker_args[@]}" -t test/ready -m 1 2>/dev/null; then break; fi
    sleep 0.2
done
mosquitto_pub "${broker_args[@]}" -t test/ready -m 1
cat > "$config" <<'JSON'
{"server":"127.0.0.1","port":"18883","topic":"homeassistant","devicename":"voltronic","clientid":"test-voltronic","username":"test-user","password":"test-only-password","influx":{"enabled":"false"}}
JSON
cat > "$poller" <<FAKE
#!/bin/bash
cat "$work/sample.json"
FAKE
chmod 755 "$poller"
test_publish() {
    count=$1
    stdbuf -oL mosquitto_sub "${broker_args[@]}" -t 'homeassistant/sensor/#' -C "$count" -W 15 -F '%t %p' -d >"$work/received.log" 2>&1 &
    subscriber_pid=$!
    for i in {1..50}; do
        if grep -q 'received SUBACK' "$work/received.log"; then break; fi
        sleep 0.1
    done
    grep -q 'received SUBACK' "$work/received.log"
    /opt/inverter-mqtt/mqtt-push.sh
    wait "$subscriber_pid"
    subscriber_pid=""
    jq -r 'to_entries[] | select(.value != null and .value != "") | "homeassistant/sensor/voltronic_\(.key) \(.value | tostring)"' "$work/sample.json" | sort >"$work/expected"
    grep '^homeassistant/sensor/' "$work/received.log" | sort >"$work/actual"
    diff -u "$work/expected" "$work/actual"
    echo "PASS: $count exact, non-duplicated state messages"
}
cat > "$work/sample.json" <<'JSON'
{"Inverter_mode":3,"AC_grid_voltage":230.3,"AC_grid_frequency":50.0,"AC_out_voltage":230,"AC_out_frequency":50,"PV_in_voltage":77.5,"PV_in_current":8.1,"PV_in_watts":623.1,"PV_in_watthour":5.1925,"PV_total_watthour":55000,"Load_total_watthour":47850,"SCC_voltage":52.6,"Load_pct":11,"Load_watt":550,"Load_watthour":4.5833,"Load_va":640,"Bus_voltage":401,"Heatsink_temperature":45,"Battery_SOC":60,"Battery_voltage":52.5,"Battery_charge_current":2,"Battery_discharge_current":0,"Battery_charge_watt":105,"Battery_discharge_watt":0,"Load_status_on":1,"SCC_charge_on":1,"AC_charge_on":0,"Battery_recharge_voltage":48,"Battery_under_voltage":44,"Battery_bulk_voltage":56.4,"Battery_float_voltage":54,"Max_grid_charge_current":2,"Max_charge_current":60,"Out_source_priority":2,"Charger_source_priority":1,"Battery_redischarge_voltage":51,"Warnings":"00000000000000000000000000000000"}
JSON
test_publish 37
cat > "$work/sample.json" <<'JSON'
{"PV_in_watts":0,"Battery_SOC":false,"Warnings":"0000  0000","AC_grid_voltage":null,"PV_total_watthour":null}
JSON
test_publish 3
printf '{malformed\n' > "$work/sample.json"
if /opt/inverter-mqtt/mqtt-push.sh; then echo "FAIL: malformed accepted"; exit 1; fi
# Only the two successful polls may have made a batch connection.
count=$(grep -c 'New client connected .* as test-voltronic-push-' "$work/broker.log" || :)
[[ "$count" == 2 ]]
echo "PASS: one actual MQTT connection per valid poll, none for malformed poll"
# Verify QoS zero and non-retained messages from the broker's own wire log.
count=$(grep -c 'Received PUBLISH from test-voltronic-push-.*(d0, q0, r0,' "$work/broker.log" || :)
[[ "$count" == 40 ]]
echo "PASS: all 40 publishes QoS 0, retain false"
# No live broker or physical inverter has been contacted.

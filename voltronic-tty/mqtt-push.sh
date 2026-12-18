#!/bin/bash
# Serial add-on telemetry: one MQTT connection per successful poll.
set -o pipefail
CONFIG=/etc/inverter/mqtt.json
log_error() { printf 'Voltronic telemetry: %s\n' "$1" >&2; }

# Keep the 1.1.2 topic names and ordering. Missing or null measurements
# are not state updates; valid zero, false and warning strings are retained.
if ! inverter_data=$(timeout 10 /opt/inverter-cli/bin/inverter_poller -1); then
    log_error "inverter poll failed or timed out"
    exit 1
fi
if ! states=$(printf '%s\n' "$inverter_data" | jq -ces '
    if length != 1 or (.[0] | type) != "object" then error("expected one poll object")
    else .[0] end
    | . as $poll
    | [
        "Inverter_mode", "AC_grid_voltage", "AC_grid_frequency",
        "AC_out_voltage", "AC_out_frequency", "PV_in_voltage",
        "PV_in_current", "PV_in_watts", "PV_in_watthour",
        "PV_total_watthour", "Load_total_watthour", "SCC_voltage",
        "Load_pct", "Load_watt", "Load_watthour", "Load_va", "Bus_voltage",
        "Heatsink_temperature", "Battery_SOC", "Battery_voltage",
        "Battery_charge_current", "Battery_discharge_current",
        "Battery_charge_watt", "Battery_discharge_watt", "Load_status_on",
        "SCC_charge_on", "AC_charge_on", "Battery_recharge_voltage",
        "Battery_under_voltage", "Battery_bulk_voltage", "Battery_float_voltage",
        "Max_grid_charge_current", "Max_charge_current", "Out_source_priority",
        "Charger_source_priority", "Battery_redischarge_voltage", "Warnings"
      ]
    | map(. as $key | $poll[$key] as $value |
        select(($value | type) == "number" or
               ($value | type) == "boolean" or
               ($value | type) == "string")
        | select($value != "")
        | {key: $key, payload: ($value | tostring)})
    | if length == 0 then error("no usable measurements") else . end
' 2>/dev/null); then
    log_error "invalid or empty poll output; no states published"
    exit 1
fi

# A timeout bounds reconnects or an unreachable broker. No credentials are
# included in process arguments or error output.
if ! printf '%s\n' "$states" | timeout 12 python3 /opt/inverter-mqtt/mqtt-publish-batch.py "$CONFIG"; then
    log_error "MQTT batch failed or timed out"
    exit 1
fi

# Keep the optional legacy InfluxDB v1 export independent of MQTT.
# It is disabled by default. Preserve field mappings and skip unmapped fields.
if [[ $(jq -r '.influx.enabled' "$CONFIG") == true ]]; then
    INFLUX_HOST=$(jq -r '.influx.host' "$CONFIG")
    INFLUX_USERNAME=$(jq -r '.influx.username' "$CONFIG")
    INFLUX_PASSWORD=$(jq -r '.influx.password' "$CONFIG")
    INFLUX_DEVICE=$(jq -r '.influx.device' "$CONFIG")
    INFLUX_PREFIX=$(jq -r '.influx.prefix' "$CONFIG")
    INFLUX_DATABASE=$(jq -r '.influx.database' "$CONFIG")
    influx_status=0
    while IFS= read -r state; do
        key=$(jq -r '.key' <<< "$state")
        value=$(jq -r '.payload' <<< "$state")
        field=$(jq -r --arg key "$key" '.influx.namingMap[$key] // empty' "$CONFIG")
        [[ -n "$field" ]] || continue
        if ! curl --silent --fail --max-time 5 -XPOST \
                "$INFLUX_HOST/write?db=$INFLUX_DATABASE&precision=s" \
                -u "$INFLUX_USERNAME:$INFLUX_PASSWORD" \
                --data-binary "$INFLUX_PREFIX,device=$INFLUX_DEVICE $field=$value" \
                >/dev/null 2>&1; then
            log_error "optional InfluxDB export failed"
            influx_status=1
            break
        fi
    done < <(jq -c '.[]' <<< "$states")
    exit "$influx_status"
fi

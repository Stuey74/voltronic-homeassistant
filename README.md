# Voltronic / MPP Solar Inverter — Home Assistant Add-on

[![License](https://img.shields.io/github/license/Stuey74/voltronic-homeassistant.svg)](LICENSE)

A Home Assistant **add-on** that monitors and controls Voltronic / Axpert / MPP Solar / Voltacon / Effekta and other OEM inverters over their RS232 or USB port, exposing grid/PV/load/battery voltages, currents, power, state-of-charge and lifetime energy counters as Home Assistant sensors (via MQTT auto-discovery). It can also send commands back to the inverter from Home Assistant.

> **Based on [ned-kelly/docker-voltronic-homeassistant](https://github.com/ned-kelly/docker-voltronic-homeassistant)**, repackaged as a native Home Assistant add-on. See [Credits](#credits) for the full lineage.

## About this fork

This repository is a maintained fork of [m-byte/voltronic-homeassistant](https://github.com/m-byte/voltronic-homeassistant).

It includes a serial communication fix for Voltronic-compatible inverters connected through native RS232 or USB-to-serial interfaces.

The fix was developed and successfully tested using:

- KODAK King OG-PLUS5.48 inverter
- Home Assistant OS running in a KVM virtual machine
- Rocky Linux 9 virtualisation host
- Native RS232 serial port passed through as `/dev/ttyS1`
- MQTT automatic sensor discovery

The serial add-on includes this fix from version **1.1.2**.

By setting values over MQTT you can build automations such as:

- Switch to _solar only_ during the day and back to _grid charging_ in the evening (or _solar + utility_ when your weather station expects clouds).
- Adjust charge/float voltages from a temperature sensor so the battery isn't charged too hard when hot or cold.
- Dynamically tune the inverter's "solar power balance".

![Example Lovelace Dashboard](images/lovelace-dashboard.jpg "Example Lovelace Dashboard")
_Example Lovelace dashboard._

![Example Grafana Dashboard](images/grafana-example.jpg "Example Grafana Dashboard")
_Example Grafana summary for deep-diving historical data._

## Requirements

- Home Assistant OS or Supervised (add-on support).
- The [MQTT integration](https://www.home-assistant.io/integrations/mqtt/) configured (e.g. the Mosquitto broker add-on) — the add-on requests MQTT automatically.
- A Voltronic / Axpert / MPP Solar based inverter connected to the Home Assistant host via USB or RS232.

## Installation

1. In Home Assistant, navigate to Settings → Apps (called Add-ons in older versions) → App Store.
2. Open the three-dot menu and select Repositories.
3. Add the following repository:

   https://github.com/Stuey74/voltronic-homeassistant

4. Install the variant that matches your inverter connection:
   - **Voltronic Inverter (USB / HID)** — for USB HID devices such as `/dev/hidraw0`.
   - **Voltronic Inverter (Serial)** — for native RS232 or USB-to-serial devices such as `/dev/ttyS1` or `/dev/ttyUSB0`.
5. Open the app's Configuration tab and select the appropriate device.
6. Save the configuration and start the app.
7. Check the app logs for successful inverter communication.
8. Verify that the inverter sensors appear in Home Assistant through MQTT automatic discovery.

For native RS232 connections, use serial version 1.1.2 or later to benefit from the serial raw-mode fix.

## Serial communication fix (v1.1.2)

### Symptoms

Some native RS232 connections may experience:

- Inverter polling timeouts.
- Missing response terminators.
- Failed QMOD and QPIGS queries.
- Missing or unavailable MQTT sensor readings.

### Cause

The Linux terminal line discipline can translate or process characters received from the inverter.

Voltronic inverter communication requires the original response bytes, including carriage return (CR) terminators, to be preserved.

### Solution

The serial poller has been patched to:

- Configure the serial interface in raw mode using `cfmakeraw()`.
- Explicitly configure the input baud rate using `cfsetispeed()`.
- Retain explicit output baud rate configuration.
- Flush both input and output queues using `TCIOFLUSH`.

The patch is automatically applied during the serial app's Docker build.

No manual modification or recompilation is required after installation.

### Tested results

Testing with a KODAK King OG-PLUS5.48 inverter confirmed:

- Successful QMOD responses.
- Successful QPIGS responses.
- Correct inverter operating mode reporting.
- Successful MQTT sensor publication.
- Successful Home Assistant MQTT discovery.

Patch source: [serial-raw-mode.patch](voltronic-tty/serial-raw-mode.patch)

## Troubleshooting

### Serial device not available

- Verify that the serial device is visible to Home Assistant.
- Check that the correct device is selected in the configuration.
- For virtual machines, verify that serial port passthrough is correctly configured.
- Ensure that no other application is using the serial port.

### Inverter polling timeouts

- Verify that serial version 1.1.2 or later is installed.
- Check the RS232 cable and inverter connection.
- Confirm that the correct serial device is selected.
- Check the app logs for QMOD and QPIGS responses.

### MQTT sensors not appearing

- Verify that the MQTT broker is running.
- Confirm that the Home Assistant MQTT integration is configured.
- Check that the inverter is responding successfully.
- Check the app logs for MQTT publishing errors.

### Migrating from the upstream repository

If an older version is already installed:

1. Back up your existing app configuration.
2. Stop the existing inverter app.
3. Add this fork's repository.
4. Install the appropriate variant, if available separately.
5. Restore or verify your configuration.
6. Start the app and check the logs and MQTT sensors.

Do not run two instances against the same serial device simultaneously.

## Configuration

| Option | Default | Description |
| --- | --- | --- |
| `device` | `/dev/hidraw0` (HID) · `/dev/ttyUSB0` (Serial) | The inverter device, chosen from the dropdown (filtered to the variant's connection type). |
| `poll_interval` | `30` | Seconds between polls. Also the interval used by the per-interval watt-hour fallback. |
| `amperage_factor` | `1.0` | Multiplier to calibrate reported current against a meter. |
| `watt_factor` | `1.0` | Multiplier to calibrate reported power. |

MQTT connection details are taken automatically from Home Assistant's MQTT service.

## Sending commands to the inverter

To change inverter state, publish a command string to the inverter's primary topic (`homeassistant/sensor/<devicename>`):

![Example, Changing the Charge Priority](images/mqtt-publish-packet.png "Changing the Charge Priority")

_(see the [protocol manual](http://forums.aeva.asn.au/uploads/293/HS_MS_MSX_RS232_Protocol_20140822_after_current_upgrade.pdf) for the complete command list)_

```
DESCRIPTION:                PAYLOAD:  OPTIONS:
----------------------------------------------------------------
Set output source priority  POP00     (Utility first)
                            POP01     (Solar first)
                            POP02     (SBU)

Set charger priority        PCP00     (Utility first)
                            PCP01     (Solar first)
                            PCP02     (Solar and utility)
                            PCP03     (Solar only)

Set the Charge/Discharge Levels & Cutoff
                            PBDV26.9  (Don't discharge the battery unless it is at 26.9v or more)
                            PBCV24.8  (Switch back to 'grid' when battery below 24.8v)
                            PBFT27.1  (Set the 'float voltage' to 27.1v)
                            PCVV28.1  (Set the 'charge voltage' to 28.1v)

Set other commands          PEa / PDa (Enable/disable buzzer)
                            PEb / PDb (Enable/disable overload bypass)
                            PEj / PDj (Enable/disable power saving)
                            PEu / PDu (Enable/disable overload restart)
                            PEx / PDx (Enable/disable backlight)
```

_Tip: when setting charge/discharge/float/cutoff voltages, see [how to optimise charging](https://batteryuniversity.com/learn/article/charging_the_lead_acid_battery) to extend battery service life._

## Lovelace dashboard (optional)

Sample Lovelace files are in [`homeassistant/`](homeassistant/) — adapt the entity names to your inverter's name if you changed it. They rely on these custom cards:

- [vertical-stack-in-card](https://github.com/custom-cards/vertical-stack-in-card)
- [circle-sensor-card](https://github.com/custom-cards/circle-sensor-card)

## Repository layout / building

This repo is the add-on **superproject**. The poller and MQTT scripts live in a companion repo, [docker-voltronic-homeassistant](https://github.com/m-byte/docker-voltronic-homeassistant), pulled into each variant as the `common/` git submodule and compiled locally on install.

```
repository.json
voltronic-hidraw/   config.yaml   Dockerfile   common/  (submodule)
voltronic-tty/      config.yaml   Dockerfile   common/  (submodule)
```

The Serial variant applies a local serial communication patch before compiling the inverter poller.

The patch is maintained in this repository at:

`voltronic-tty/serial-raw-mode.patch`

It is automatically applied by the Serial variant's Dockerfile. The USB / HID variant is not affected by this serial-specific patch.

To build/run the poller standalone (Linux / macOS / Windows via Cygwin), clone the common repo and:

```
cd sources/inverter-cli && cmake . && make

USAGE:  ./inverter_poller <args> [-r <command>], [-h | --help], [-1 | --run-once]
  -r <raw-command>   TX 'raw' command to the inverter
  -h | --help        This help message
  -1 | --run-once    Run one iteration and exit
  -d                 Additional debugging
```

## Credits

This project builds on the work of others:

- **[ned-kelly/docker-voltronic-homeassistant](https://github.com/ned-kelly/docker-voltronic-homeassistant)** — the original Home Assistant / MQTT project this add-on is forked from.
- **[manio/skymax-demo](https://github.com/manio/skymax-demo)** — the `inverter_poller` is derived from this C monitoring application ([background article](https://skyboo.net/2017/03/monitoring-voltronic-power-axpert-mex-inverter-under-linux/)).

- **[m-byte/voltronic-homeassistant](https://github.com/m-byte/voltronic-homeassistant)** — upstream Home Assistant add-on packaging and integration.
- **[Stuey74/voltronic-homeassistant](https://github.com/Stuey74/voltronic-homeassistant)** — serial raw-mode communication fix, version 1.1.2 integration, testing and fork maintenance.

## Related projects

- [EPEver MPPT Stats (MQTT, Docker)](https://github.com/ned-kelly/docker-epever-homeassistant)
- [LeChacal.com CT Clamp current/energy monitors](https://github.com/ned-kelly/docker-lechacal-homeassistant)

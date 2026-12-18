FROM debian:trixie

RUN apt update && apt install -y \
        curl \
        git \
        build-essential \
        cmake \
        jq \
        patch \
        mosquitto-clients \
        python3 \
        python3-paho-mqtt

# Shared poller sources + default config come from the "common" submodule.
ADD common/sources/ /opt/
ADD common/config/ /etc/inverter/

# Configure the serial port in raw mode so CR terminators are not translated
# by the terminal line discipline (required for reliable Voltronic replies).
COPY serial-raw-mode.patch /tmp/serial-raw-mode.patch
RUN cd /opt && patch -p1 < /tmp/serial-raw-mode.patch && rm /tmp/serial-raw-mode.patch

# Override telemetry only; the upstream submodule and control path stay pinned.
COPY mqtt-push.sh mqtt-publish-batch.py /opt/inverter-mqtt/
COPY mqtt-push-logging.patch /tmp/mqtt-push-logging.patch
RUN chmod 755 /opt/inverter-mqtt/mqtt-push.sh && \
    cd /opt && patch --fuzz=0 -p1 < /tmp/mqtt-push-logging.patch && \
    rm /tmp/mqtt-push-logging.patch

RUN cd /opt/inverter-cli && \
    mkdir bin && cmake . && make && mv inverter_poller bin/

HEALTHCHECK \
    --interval=30s \
    --timeout=10s \
    --start-period=1m \
    --retries=3 \
  CMD /opt/healthcheck

WORKDIR /opt
ENTRYPOINT ["/bin/bash", "/opt/inverter-mqtt/entrypoint.sh"]

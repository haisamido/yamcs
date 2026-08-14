#!/usr/bin/env bash

# If running as root (Docker Compose), fix bind-mount ownership and drop privileges.
# If already non-root (Kubernetes with runAsUser), run directly.

# Stop any leftover Yamcs process from a previous unclean shutdown
pkill -f 'yamcs' 2>/dev/null || true

if [ "$(id -u)" = "0" ]; then
    # Only chown writable paths — skip read-only bind mounts (etc/, mdb/,
    # displays/, decoders/) to avoid changing host file ownership.
    mkdir -p /opt/yamcs/log

    chown -R "${SERVICE_UID}:${SERVICE_GID}" \
        /opt/yamcs/yamcs-data \
        /opt/yamcs/cache \
        /opt/yamcs/lib \
        /opt/yamcs/log \
        /opt/yamcs/var \
        2>/dev/null || true

    # Shared volumes: set group to shared GID and setgid bit so new files
    # inherit the shared group. In Kubernetes, fsGroup handles this instead.
    if [ -n "${SHARED_GID}" ]; then
        for dir in /opt/yamcs/incoming; do
            chgrp -R "${SHARED_GID}" "${dir}" 2>/dev/null || true
            chmod -R g+rwX "${dir}" 2>/dev/null || true
            find "${dir}" -type d -exec chmod g+s {} + 2>/dev/null || true
            setfacl -R -d -m g::rwX "${dir}" 2>/dev/null || true
        done
    fi

    exec gosu "${SERVICE_UID}:${SERVICE_GID}" "$0" "$@"
fi

# Shared volumes: relax umask so new files are group-writable.
# Only affects this service process — root setup phase keeps 0022.
[ -n "${SHARED_GID}" ] && umask 0002

# Explicit cd — WORKDIR is not guaranteed when overridden via Helm ConfigMap
cd /opt/yamcs

# Compile mission-specific decoders into a JAR (if decoder sources are mounted)
if [ -d /opt/yamcs/decoders ] && ls /opt/yamcs/decoders/*.java 1>/dev/null 2>&1; then
    echo "Compiling mission decoders..."
    BUILD_DIR=/tmp/decoder-build
    rm -rf ${BUILD_DIR}
    mkdir -p ${BUILD_DIR}

    # Compile all .java files against Yamcs classpath
    javac -cp "/opt/yamcs/lib/*" \
          -d ${BUILD_DIR} \
          /opt/yamcs/decoders/*.java

    # Package into JAR and place on classpath
    jar cf /opt/yamcs/lib/ext/mission-decoders.jar -C ${BUILD_DIR} .
    rm -rf ${BUILD_DIR}
    echo "Mission decoders compiled successfully."
fi

# Example selection: if YAMCS_EXAMPLE is set, overlay that example's config
EXAMPLES_DIR=/opt/yamcs/examples
if [ -n "${YAMCS_EXAMPLE}" ]; then
    EXAMPLE_DIR="${EXAMPLES_DIR}/${YAMCS_EXAMPLE}"
    if [ ! -d "${EXAMPLE_DIR}" ]; then
        echo "ERROR: Example '${YAMCS_EXAMPLE}' not found. Available examples:"
        ls -1 "${EXAMPLES_DIR}" 2>/dev/null || echo "  (none)"
        exit 1
    fi
    echo "Loading example: ${YAMCS_EXAMPLE}"

    # Overlay example config into the runtime directories
    [ -d "${EXAMPLE_DIR}/etc" ] && cp -a "${EXAMPLE_DIR}/etc/"* /opt/yamcs/etc/
    [ -d "${EXAMPLE_DIR}/mdb" ] && cp -a "${EXAMPLE_DIR}/mdb/"* /opt/yamcs/mdb/
    [ -d "${EXAMPLE_DIR}/displays" ] && cp -a "${EXAMPLE_DIR}/displays/"* /opt/yamcs/displays/
    [ -d "${EXAMPLE_DIR}/stacks" ] && mkdir -p /opt/yamcs/stacks && cp -a "${EXAMPLE_DIR}/stacks/"* /opt/yamcs/stacks/
fi

# Start yamcsd
mkdir -p /opt/yamcs/var/run
/opt/yamcs/bin/yamcsd --etc-dir /opt/yamcs/etc --data-dir /opt/yamcs/yamcs-data &
echo $! > /opt/yamcs/var/run/pid

tail -f /dev/null

#------------------------------------------------------------------------------------
# run yamcs in the background
#------------------------------------------------------------------------------------
# mkdir -p ${YAMCS_VAR_DIR}/run/

# ${YAMCS_BIN_DIR}/yamcsd \
#   --log <LEVEL> \
#   --log-config ${YAMCS_LOG_CONFIG} \
#   --etc-dir ${YAMCS_ETC_DIR} \
#   --data-dir ${YAMCS_DATA_DIR} \
#   --cache-dir ${YAMCS_CACHE_DIR} \
#   --netty-leak-detection ${YAMCS_NETTY_LEAK_DETECTION_LEVEL} &
# echo $! > ${YAMCS_VAR_DIR}/run/pid
# #------------------------------------------------------------------------------------
# tail -f /dev/null

# The following environment variables may be specified.
# YAMCS_DATA_DIR
# Path to data directory.

# YAMCS_ETC_DIR
# Path to configuration directory.

# YAMCS_CACHE_DIR
# Path to cache directory.
# The apps of the umbrella on the setmy.info Elixir image, installed the way the
# setmy-info-elixir RPM installs them (rpm/), and started the same way: smi-elixir-start
# <app>, the ExecStart of setmy-info-elixir@<app>.service.
#
# From the umbrella root, the build context (see .dockerignore):
#
#     smi-docker-prepare     # make dist: _build/dist
#     smi-docker-build       # build.sh: image name, version, APP_NAME
#
# The apps are compiled on the build machine, as for the RPM and as the Java images take the
# jar of `mvn install`: its /opt/erlang and /opt/elixir are the versions of the image.
ARG APP_NAME
ARG VERSION
ARG BUILD_DATE
ARG VCS_REF

FROM setmyinfo/setmy-info-rocky-elixir:latest

ARG APP_NAME
ARG VERSION
ARG BUILD_DATE
ARG VCS_REF

LABEL org.opencontainers.image.title="setmy.info Elixir" \
      org.opencontainers.image.description="setmy.info Elixir umbrella apps, serving ${APP_NAME} by default" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${VCS_REF}" \
      org.opencontainers.image.created="${BUILD_DATE}" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.documentation="https://github.com/setmy-info/setmy.info-elixir/blob/master/README.md" \
      org.opencontainers.image.source="https://github.com/setmy-info/setmy.info-elixir" \
      org.opencontainers.image.url="https://github.com/setmy-info/setmy.info-elixir" \
      org.opencontainers.image.base.name="setmyinfo/setmy-info-rocky-elixir:latest"

# The paths of the RPM: SMI_ELIXIR_LIB_DIR of setmy-info-scripts' elixir.sh, /opt/setmy.info/lib/elixir.
COPY _build/dist/modules /opt/setmy.info/lib/elixir/modules
COPY _build/dist/config /opt/setmy.info/lib/elixir/config
COPY _build/dist/LICENSE /opt/setmy.info/lib/elixir/LICENSE
COPY _build/dist/src/main/sh/bin/smi-elixir-start /opt/setmy.info/bin/smi-elixir-start

# Read-only for the service user; its working directory (and tmp/ of the SQLite file of the
# local and ci profiles) writable.
RUN chown -R root:root /opt/setmy.info/lib/elixir/modules /opt/setmy.info/lib/elixir/config \
        /opt/setmy.info/lib/elixir/LICENSE /opt/setmy.info/bin/smi-elixir-start && \
    chmod -R go+rX /opt/setmy.info/lib/elixir/modules /opt/setmy.info/lib/elixir/config && \
    chmod 0644 /opt/setmy.info/lib/elixir/LICENSE && \
    chmod 0755 /opt/setmy.info/bin/smi-elixir-start && \
    install -d -o microservice -g microservice /var/opt/setmy.info/microservice/tmp && \
    test -d "/opt/setmy.info/lib/elixir/modules/${APP_NAME}" && \
    ls -la /opt/setmy.info/lib/elixir/modules /opt/setmy.info/lib/elixir/config

# What setmy-info-elixir@<app>.service and its env files give the start script:
# SMI_NAME the app (the instance name %i), SMI_PROFILES the profiles (machine.env), and the
# HTTP edge of config/runtime.exs - every interface of the container, not 127.0.0.1.
ENV SMI_NAME=${APP_NAME}
ENV SMI_PROFILES=live
ENV SETMY_INFO_HTTP_BIND=0.0.0.0
ENV SETMY_INFO_LOG_LEVEL=info

WORKDIR /var/opt/setmy.info/microservice

# smi.server.port of example_service; the demo apps' ports are in config/config.exs.
EXPOSE 8141/tcp

USER microservice

# exec: SIGTERM reaches the VM, which shuts down gracefully.
CMD [ "sh", "-c", "exec smi-elixir-start \"${SMI_NAME}\"" ]

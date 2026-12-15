# Read by smi-docker-prepare, smi-docker-build and smi-docker-push (setmy-info-scripts,
# lib/docker.sh) in the project root: the image setmyinfo/setmy-info-elixir:<version> and :latest.
#
#     smi-docker-prepare     # make dist: compiles the live build into _build/dist
#     smi-docker-build
#     smi-docker-push
#
# The image carries every app, as the RPM does; SMI_NAME says which one a container serves,
# APP_NAME (example_service by default) is its default.
APP_NAME="${APP_NAME:-example_service}"
DOCKER_PROJECT_NAME=setmy-info-elixir
# @version of the umbrella's mix.exs, as rpm/Makefile reads it.
DOCKER_PROJECT_VERSION=$(sed -n 's/^ *@version "\([0-9.]*\)".*/\1/p' mix.exs)
DOCKER_BUILD_ARGS="APP_NAME"
DOCKER_FILE=src/main/docker/Dockerfile

# The installed layout of the apps (rpm/Makefile), compiled here with the Erlang/OTP and
# Elixir of /opt - the same versions as in setmyinfo/setmy-info-rocky-elixir.
docker_prepare() {
    make dist
}

docker_build() {
    [ -d "_build/dist/modules/${APP_NAME}" ] || {
        echo "No _build/dist/modules/${APP_NAME}: run smi-docker-prepare first"
        return 1
    }
}

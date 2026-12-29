# The SAME file in every setmy.info Elixir umbrella; what differs is in project.mk.
# SRCNAME, HOSTS_PREFIX and, when needed, HELP_NOTE.
include project.mk
REPO     := $(abspath $(CURDIR)/..)
# @version of the umbrella's mix.exs; RELEASE is the Jenkins build number (SMI_RPM_RELEASE).
VERSION  := $(shell sed -n 's/^ *@version "\([0-9.]*\)".*/\1/p' $(REPO)/mix.exs)
RELEASE  ?= $(or $(SMI_RPM_RELEASE),1)
TOPDIR   := $(shell rpm --eval '%{_topdir}')
STAGE    := $(CURDIR)/.stage
TARBALL  := $(TOPDIR)/SOURCES/$(SRCNAME)-$(VERSION).tar.gz

SPECS    := $(sort $(wildcard *.spec))
# The build machine's architecture (x86_64, aarch64, ...): the RPMs carry a native
# NIF (argon2_elixir), so they are arch-specific, not noarch.
ARCH     := $(shell rpm --eval '%{_arch}')
RPM_LIVE := $(TOPDIR)/RPMS/$(ARCH)/$(SRCNAME)-$(VERSION)-$(RELEASE).$(ARCH).rpm
RPM_TEST := $(TOPDIR)/RPMS/$(ARCH)/$(SRCNAME)-test-$(VERSION)-$(RELEASE).$(ARCH).rpm

RPMBUILD := rpmbuild --quiet -D 'smi_version $(VERSION)' -D 'smi_release $(RELEASE)'

DEPLOY_USER ?= deploy
# No machine is named in this repository: [user@]host[:port], several separated by spaces,
# come from the CI job (<HOSTS_PREFIX>_TEST_HOSTS, <HOSTS_PREFIX>_LIVE_HOSTS) or the command line.
TEST_HOSTS  ?= $($(HOSTS_PREFIX)_TEST_HOSTS)
LIVE_HOSTS  ?= $($(HOSTS_PREFIX)_LIVE_HOSTS)
REMOTE_DIR  ?= /home/deploy/deploy
INCOMING    ?= /var/opt/setmy.info/incoming

SMI_DEPLOY  = SMI_DEPLOY_USER=$(DEPLOY_USER) SMI_DEPLOY_REMOTE_DIR=$(REMOTE_DIR) \
              SMI_DEPLOY_INCOMING_DIR=$(INCOMING) smi-deploy

.PHONY: all rpms dist tarball spec-check upload-test upload-live move-test move-live \
        deploy-test deploy-live clean help

all: rpms

# Always rebuilt: mix knows what changed, make does not.
rpms: tarball
	for spec in $(SPECS); do $(RPMBUILD) -bb $$spec || exit 1; done

# The installed layout of the apps, without the packaging: modules/<app>/{ebin,priv} of every
# app of the live build except formatter (a mix format plugin), config/ (sys.config and
# runtime.exs, what the apps read at start), src/main/sh and LICENSE. The tarball of the RPMs
# packs it; the Docker image copies it (build.sh: smi-docker-prepare runs `make dist`).
SRCDIR   := $(STAGE)/$(SRCNAME)-$(VERSION)
BUILDLIB := $(REPO)/_build/live/lib
DIST     ?= $(REPO)/_build/dist

dist:
	test -n "$(DIST)" && rm -rf $(DIST) && mkdir -p $(DIST)/modules $(DIST)/config $(DIST)/src/main
	cd $(REPO) && MIX_ENV=live mix compile
	for app in $$(ls $(BUILDLIB)); do \
	    [ "$$app" = formatter ] && continue; \
	    mkdir -p $(DIST)/modules/$$app && cp -a $(BUILDLIB)/$$app/ebin $(DIST)/modules/$$app/ || exit 1; \
	    if [ -e $(BUILDLIB)/$$app/priv ]; then cp -RL $(BUILDLIB)/$$app/priv $(DIST)/modules/$$app/ || exit 1; fi; \
	done
	cd $(REPO) && elixir -e 'IO.write(:io_lib.format("~p.~n", [Config.Reader.read!("config/config.exs", env: :live)]))' \
	    > $(DIST)/config/sys.config
	cp -a $(REPO)/config/runtime.exs $(REPO)/config/apps.exs $(DIST)/config/
	cp -a $(REPO)/src/main/sh $(DIST)/src/main/
	cp -a $(REPO)/LICENSE $(DIST)/

tarball:
	rm -rf $(STAGE) && mkdir -p $(TOPDIR)/SOURCES
	$(MAKE) dist DIST=$(SRCDIR)
	tar -C $(STAGE) -czf $(TARBALL) $(SRCNAME)-$(VERSION)
	rm -rf $(STAGE)

spec-check:
	for spec in $(SPECS); do rpmspec -D 'smi_version $(VERSION)' -D 'smi_release $(RELEASE)' -q $$spec || exit 1; done

define require_hosts
@[ -n "$(1)" ] || { echo "no hosts: set $(2) or $(HOSTS_PREFIX)_$(2), e.g. make deploy-test TEST_HOSTS='one.example.com two.example.com:2222'"; exit 1; }
endef

upload-test:
	$(call require_hosts,$(TEST_HOSTS),TEST_HOSTS)
	SMI_DEPLOY_HOSTS="$(TEST_HOSTS)" $(SMI_DEPLOY) upload $(RPM_TEST)

upload-live:
	$(call require_hosts,$(LIVE_HOSTS),LIVE_HOSTS)
	SMI_DEPLOY_HOSTS="$(LIVE_HOSTS)" $(SMI_DEPLOY) upload $(RPM_LIVE)

move-test:
	$(call require_hosts,$(TEST_HOSTS),TEST_HOSTS)
	SMI_DEPLOY_HOSTS="$(TEST_HOSTS)" $(SMI_DEPLOY) handover $(notdir $(RPM_TEST))

move-live:
	$(call require_hosts,$(LIVE_HOSTS),LIVE_HOSTS)
	SMI_DEPLOY_HOSTS="$(LIVE_HOSTS)" $(SMI_DEPLOY) handover $(notdir $(RPM_LIVE))

deploy-test: upload-test move-test

deploy-live: upload-live move-live

clean:
	rm -rf $(STAGE)
	rm -f $(RPM_LIVE) $(RPM_TEST) $(TARBALL)

help:
	@echo "make              build the RPMs: $(notdir $(RPM_LIVE)) $(notdir $(RPM_TEST))"
	@echo "make deploy-test  upload and hand over the TEST RPM to $(TEST_HOSTS)"
	@echo "make deploy-live  upload and hand over the LIVE RPM to $(LIVE_HOSTS)"
	@echo "                  (or upload-test/move-test, upload-live/move-live one by one)"
	@echo "make dist         the installed layout of the apps into _build/dist (the Docker image's)"
	@echo "make spec-check   parse the specs"
	@echo "make clean        remove the RPMs and the tarball"
	@[ -z "$(HELP_NOTE)" ] || printf '\n%s\n' "$(HELP_NOTE)"

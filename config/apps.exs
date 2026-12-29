# The apps of the umbrella, the only list of them: umbrella.exs (releases, reports, the
# daemons of the test tiers) and the other files of config/ read it from here.
[
    # Services: an HTTP endpoint and an OTP release each.
    deployable: [:example_service, :bpmn_service],
    # The services the integration and e2e tiers start as daemons and test against: not
    # bpmn_service, which needs PostgreSQL (its tables are PostgreSQL only), while the tiers
    # run on SQLite.
    tested: [:example_service],
    # Libraries: no release, but an SBOM and security reports.
    libraries: [
        :boot,
        :bpmn,
        :bpmn_starter,
        :commons,
        :cryptography,
        :executor,
        :formatter,
        :jwt
    ]
]

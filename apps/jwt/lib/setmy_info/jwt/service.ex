defmodule SetmyInfo.Jwt.Service do
    @moduledoc """
    A named JWT service: the algorithm, its keys, the issuer and the default
    lifetime of tokens (java-jwt-models: `JWTService`). Tokens name their
    service, so the keys stay in one place and out of the token data.

        SetmyInfo.Jwt.Service.new(
            service_name: "JWT_FOR_FRONTENDS_SERVICE",
            issuer: "Hear And See Systems LLC",
            key: "a secret of at least 32 bytes for HS256 ............",
            algorithm_name: "HS256",
            expiration_minutes: 15
        )
        |> SetmyInfo.Jwt.Service.init!()

        SetmyInfo.Jwt.Service.new(
            service_name: "RSA_JWT_FOR_FRONTENDS_SERVICE",
            issuer: "Hear And See Systems LLC",
            private_key_file_name: "priv.key.der",
            public_key_file_name: "pub.key.pem",
            algorithm_name: "RS256",
            expiration_minutes: 15
        )
        |> SetmyInfo.Jwt.Service.init!()

    The algorithms are those of `SetmyInfo.Cryptography.Jws`: `HS256`, `HS384`,
    `HS512` with `key` (a secret at least as long as the hash), `RS256`..`RS512`,
    `ES256`..`ES512` and `EdDSA` with key files (PEM, DER, raw Ed25519 bytes)
    or keys given as `private_key` / `public_key` (their bytes, or decoded).
    A service with only the public key verifies tokens and cannot sign them.

    `init!/1` checks the algorithm and keys, reads the key files and
    registers the service under its name (`:persistent_term`), once:
    `instance/1` finds it.
    """

    alias SetmyInfo.Cryptography.Jws
    alias SetmyInfo.Jwt.ServiceError

    defstruct [
        :service_name,
        :issuer,
        :key,
        :algorithm_name,
        :expiration_minutes,
        :private_key_file_name,
        :public_key_file_name,
        :private_key,
        :public_key
    ]

    @type t :: %__MODULE__{
            service_name: String.t(),
            issuer: String.t() | nil,
            key: binary() | nil,
            algorithm_name: String.t() | nil,
            expiration_minutes: non_neg_integer() | nil,
            private_key_file_name: Path.t() | nil,
            public_key_file_name: Path.t() | nil,
            private_key: term(),
            public_key: term()
          }

    @doc "A service from the fields of the struct; unknown fields raise `KeyError`."
    @spec new(keyword()) :: t()
    def new(fields), do: struct!(__MODULE__, fields)

    @doc """
    Checks, completes and registers `service`; returns it. Raises
    `SetmyInfo.Jwt.ServiceError` when a service of that name exists, or the
    algorithm or a key is missing or unusable.
    """
    @spec init!(t()) :: t()
    def init!(%__MODULE__{service_name: name} = service) do
        if instance(name), do: raise(ServiceError, ~s(Instance of service by name "#{name}" exists!))
        service = find_algorithm!(service)
        :persistent_term.put({__MODULE__, name}, service)
        service
    end

    @doc """
    `service` with its algorithm checked and its keys read and checked, not
    registered.
    """
    @spec find_algorithm!(t()) :: t()
    def find_algorithm!(%__MODULE__{algorithm_name: nil}),
        do: raise(ServiceError, "Algorithm name should be set")

    def find_algorithm!(%__MODULE__{algorithm_name: algorithm} = service) do
        if not Jws.supported?(algorithm),
            do: raise(ServiceError, ~s(Algorithm "#{algorithm}" is not supported!))

        service = read_keys!(service)

        for {use, key} <- keys(service), key != nil do
            with {:error, message} <- Jws.check_key(algorithm, key, use) do
                raise ServiceError, ~s(Illegal arguments for "#{algorithm}" algorithm key: #{message})
            end
        end

        if Enum.all?(keys(service), fn {_use, key} -> key == nil end),
            do: raise(ServiceError, ~s(Algorithm "#{algorithm}" needs a key))

        service
    end

    @doc "The registered service named `service_name`, or `nil`."
    @spec instance(String.t()) :: t() | nil
    def instance(service_name), do: :persistent_term.get({__MODULE__, service_name}, nil)

    @doc "`instance/1` that raises `SetmyInfo.Jwt.ServiceError` for an unknown name."
    @spec instance!(String.t()) :: t()
    def instance!(service_name) do
        instance(service_name) ||
            raise ServiceError, ~s(No service by name "#{service_name}": create it with init!/1 first)
    end

    @doc "The key tokens are signed with: the secret, or the private key."
    @spec signing_key!(t()) :: term()
    def signing_key!(%__MODULE__{algorithm_name: "HS" <> _size, key: key}), do: key

    def signing_key!(%__MODULE__{private_key: nil, service_name: name}),
        do: raise(ServiceError, ~s(Service "#{name}" has no private key: it verifies tokens only))

    def signing_key!(%__MODULE__{private_key: key}), do: key

    @doc "The key tokens are verified with: the secret, or the public key."
    @spec verification_key!(t()) :: term()
    def verification_key!(%__MODULE__{algorithm_name: "HS" <> _size, key: key}), do: key

    def verification_key!(%__MODULE__{public_key: nil, service_name: name}),
        do: raise(ServiceError, ~s(Service "#{name}" has no public key: it signs tokens only))

    def verification_key!(%__MODULE__{public_key: key}), do: key

    defp keys(%__MODULE__{algorithm_name: "HS" <> _size, key: key}), do: [private: key]

    defp keys(%__MODULE__{private_key: private, public_key: public}),
        do: [private: private, public: public]

    defp read_keys!(%__MODULE__{algorithm_name: "HS" <> _size} = service), do: service

    defp read_keys!(service) do
        %{
            service
            | private_key:
                key!(service.private_key_file_name, service.private_key, &Jws.decode_private_key/1),
                public_key:
                    key!(service.public_key_file_name, service.public_key, &Jws.decode_public_key/1)
        }
    end

    defp key!(nil, key, decode) when is_binary(key), do: decoded!(decode.(key), "the given key")
    defp key!(nil, key, _decode), do: key

    defp key!(file_name, _key, decode) do
        case File.read(file_name) do
            {:ok, bytes} -> decoded!(decode.(bytes), ~s(key file "#{file_name}"))
            {:error, reason} -> raise ServiceError, ~s(Can't read key file "#{file_name}": #{reason})
        end
    end

    defp decoded!({:ok, key}, _what), do: key

    defp decoded!(:error, what),
        do: raise(ServiceError, "Can't decode #{what}: not a PEM, DER or raw key")
end

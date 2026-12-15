defmodule SetmyInfo.Jwt.ServiceError do
    @moduledoc "A service that cannot be set up or used (java-jwt-models: `UncheckedException`)."
    defexception [:message]
end

defmodule SetmyInfo.Jwt.ForbiddenError do
    @moduledoc "A token that must not be trusted: malformed, another algorithm, a bad signature, not yet valid."
    defexception [:message]

    @type t :: %__MODULE__{message: String.t() | nil}
end

defmodule SetmyInfo.Jwt.ExpiredError do
    @moduledoc "A valid token whose `exp` has passed."
    defexception [:message]

    @type t :: %__MODULE__{message: String.t() | nil}
end

defmodule SetmyInfo.Jwt.NotParsedError do
    @moduledoc "Reading parsed claims from a token that was built, not parsed."
    defexception message: "Token is not parsed!"
end

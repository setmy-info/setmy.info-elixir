defmodule SetmyInfo.Commons.String.Operations do
    @moduledoc """
    String operations. Direct port of `info.setmy.string.operations`
    (clj-commons) / `smi_python_commons.string.operations` (python-commons),
    keeping the same function names and the same argument order.

    Deliberate differences from the two originals, all forced by the language
    rather than chosen:

    * `to_short/2`, `to_long/2` and `to_double/2` from the Clojure original are
      absent - the BEAM has exactly one integer type and one float type, so
      they would be `to_int/2` and `to_float/2` under four extra names. The
      Python port already dropped them for the same reason.
    * `find_named_placeholders/2` de-duplicates (Clojure's `distinct`); the
      Python port has an open `TODO` to do the same, so Clojure is followed
      here as the base implementation.
    * `combined_list/3` drops pairs containing `nil` (Clojure's explicit
      filter). Python's `str.join` would raise on those instead.
    """

    alias SetmyInfo.Commons.Collection.Operations, as: CollectionOperations

    @comma_string ","
    @empty_string ""
    @placeholder_pattern ~r/\$\{(.*?)\}/

    @doc "The default `split_and_trim/2` delimiter: `\",\"`."
    @spec comma_string() :: String.t()
    def comma_string, do: @comma_string

    @doc "The empty string `\"\"`, the default for the `default_text`/`join_text` arguments below."
    @spec empty_string() :: String.t()
    def empty_string, do: @empty_string

    @doc "Splits on `delimiter` (default comma) and trims every fragment."
    @spec split_and_trim(String.t(), String.t()) :: [String.t()]
    def split_and_trim(text, delimiter \\ @comma_string) do
        text |> String.split(delimiter) |> trim_list()
    end

    @doc "Trims leading and trailing whitespace from every string in the list."
    @spec trim_list([String.t()]) :: [String.t()]
    def trim_list(strings_list), do: Enum.map(strings_list, &String.trim/1)

    @doc """
    `"true"`/`"yes"` and `"false"`/`"no"` (any case) convert; anything else
    raises, same as both originals. `nil` yields `default_value`, and a `nil`
    default degrades to `false` - the Clojure original's `(or default-value
    false)`, which its own test suite exercises directly.
    """
    @spec to_boolean(String.t() | nil, boolean() | nil) :: boolean()
    def to_boolean(text, default_value \\ false)
    def to_boolean(nil, nil), do: false
    def to_boolean(nil, default_value), do: default_value

    def to_boolean(text, _default_value) do
        case String.downcase(text) do
            value when value in ["true", "yes"] -> true
            value when value in ["false", "no"] -> false
            _other -> raise ArgumentError, "Invalid boolean value"
        end
    end

    @doc """
    Whole-string integer parse. `"123.123"` does NOT parse to `123` (both
    originals reject it too - Python's `int()` raises, Clojure's
    `Integer/parseInt` throws), so the default is returned instead.
    """
    @spec to_int(String.t() | nil, number() | nil) :: number()
    def to_int(text, default_value \\ 0)
    def to_int(nil, nil), do: 0
    def to_int(nil, default_value), do: default_value

    def to_int(text, default_value) do
        case Integer.parse(text) do
            {value, @empty_string} -> value
            _other -> default_value || 0
        end
    end

    @doc """
    Whole-string float parse (`"1.5"` -> `1.5`; `"1.5abc"` does not parse).
    `nil` text or an unparsable string yields `default_value`, and a `nil`
    default degrades to `0.0`, mirroring `to_int/2`.
    """
    @spec to_float(String.t() | nil, number() | nil) :: number()
    def to_float(text, default_value \\ 0.0)
    def to_float(nil, nil), do: 0.0
    def to_float(nil, default_value), do: default_value

    def to_float(text, default_value) do
        case Float.parse(text) do
            {value, @empty_string} -> value
            _other -> default_value || 0.0
        end
    end

    @doc """
    Parses JSON, falling back to `default_value` on any decode failure - the
    Python port's behaviour. The Clojure original lets the exception escape.
    """
    @spec json_to_object(String.t() | nil, term()) :: term()
    def json_to_object(text, default_value \\ %{})
    def json_to_object(nil, default_value), do: default_value

    def json_to_object(text, default_value) do
        case JSON.decode(text) do
            {:ok, parsed} -> parsed
            {:error, _reason} -> default_value
        end
    end

    @doc """
    Parses a YAML document, falling back to `default_value` when `text` is
    `nil` or fails to parse. Keys stay strings (see
    `SetmyInfo.Commons.Yaml.Parser`).
    """
    @spec yaml_to_object(String.t() | nil, term()) :: term()
    def yaml_to_object(text, default_value \\ %{})
    def yaml_to_object(nil, default_value), do: default_value

    def yaml_to_object(text, default_value) do
        case YamlElixir.read_from_string(text) do
            {:ok, parsed} -> parsed
            {:error, _reason} -> default_value
        end
    end

    @doc """
    Lists every distinct `${name}` placeholder in `text`, in first-appearance
    order. `as_clean: true` (the default) returns bare names, `false` returns
    them still wrapped in `${...}`.
    """
    @spec find_named_placeholders(String.t(), boolean()) :: [String.t()]
    def find_named_placeholders(text, as_clean \\ true) do
        @placeholder_pattern
        |> Regex.scan(text)
        |> Enum.uniq()
        |> Enum.map(fn [wrapped, name] -> if as_clean, do: name, else: wrapped end)
    end

    @doc "Replaces every `${place_holder_name}` occurrence; `nil` replaces with an empty string."
    @spec replace_named_placeholder(String.t(), String.t(), String.t() | nil) :: String.t()
    def replace_named_placeholder(text, place_holder_name, replacement) do
        String.replace(text, "${" <> place_holder_name <> "}", replacement || @empty_string)
    end

    @doc """
    Cartesian product of two string lists, each pair joined by `join_text`.
    Pairs containing `nil` are dropped.

        iex> alias SetmyInfo.Commons.String.Operations
        iex> Operations.combined_list(["A", "B"], ["X", "Y"], ":")
        ["A:X", "A:Y", "B:X", "B:Y"]
    """
    @spec combined_list([String.t() | nil], [String.t() | nil], String.t()) :: [String.t()]
    def combined_list(list1, list2, join_text \\ @empty_string) do
        list1
        |> CollectionOperations.product_as_pairs(list2)
        |> Enum.reject(fn {left, right} -> is_nil(left) or is_nil(right) end)
        |> Enum.map(fn {left, right} -> to_string(left) <> join_text <> to_string(right) end)
    end

    @doc """
    `combined_list/3` with a filter. `func` is genuinely optional in both
    originals, and in both of them a missing `func` yields an empty list
    (Clojure's `when (and (not (nil? func)) ...)`, Python's `if func is not
    None and func(sum_item)`); that quirk is preserved rather than "fixed",
    since `Config.Application`'s file discovery relies on always passing one.
    """
    @spec combined_by_function_list(
            [String.t()],
            [String.t()],
            String.t(),
            (String.t() -> boolean()) | nil
          ) ::
              [String.t()]
    def combined_by_function_list(list1, list2, join_text \\ @empty_string, func \\ nil) do
        result =
            for item1 <- list1, item2 <- list2, reduce: [] do
                acc ->
                    sum_item = to_string(item1) <> join_text <> to_string(item2)
                    if not is_nil(func) and func.(sum_item), do: [sum_item | acc], else: acc
            end

        Enum.reverse(result)
    end

    @doc "Clojure's `nil-to-default` / Python's `none_to_default`."
    @spec nil_to_default(String.t() | nil, String.t()) :: String.t()
    def nil_to_default(text, default_text \\ @empty_string)
    def nil_to_default(nil, default_text), do: default_text
    def nil_to_default(text, _default_text), do: text

    @doc """
    Returns the `binary` as UTF-8 text: `{:ok, text}` when it is valid
    UTF-8, `:error` otherwise (binary content, or text in another encoding).
    A leading UTF-8 byte order mark is removed. Elixir strings are UTF-8
    binaries, so valid content is returned as it is, nothing is converted.

        iex> SetmyInfo.Commons.String.Operations.binary_to_text("Hello World!\\n")
        {:ok, "Hello World!\\n"}

        iex> SetmyInfo.Commons.String.Operations.binary_to_text(<<0xEF, 0xBB, 0xBF, "Tere">>)
        {:ok, "Tere"}

        iex> SetmyInfo.Commons.String.Operations.binary_to_text(<<0xFF, 0xFE>>)
        :error
    """
    @spec binary_to_text(binary()) :: {:ok, String.t()} | :error
    def binary_to_text(<<0xEF, 0xBB, 0xBF, rest::binary>>), do: valid_text(rest)
    def binary_to_text(binary) when is_binary(binary), do: valid_text(binary)

    defp valid_text(text), do: if(String.valid?(text), do: {:ok, text}, else: :error)

    @doc """
    `binary_to_text/1` that returns the text itself, or raises
    `ArgumentError` when the binary is not valid UTF-8.

        iex> SetmyInfo.Commons.String.Operations.binary_to_text!("Hello World!")
        "Hello World!"
    """
    @spec binary_to_text!(binary()) :: String.t()
    def binary_to_text!(binary) do
        case binary_to_text(binary) do
            {:ok, text} -> text
            :error -> raise ArgumentError, "binary is not valid UTF-8 text"
        end
    end

    @doc """
    The reverse of `binary_to_text/1`: returns `text` as UTF-8 bytes,
    `{:ok, binary}`, ready to encrypt or write. `text` can be a string, a
    charlist (`~c"Tere"`, as Erlang functions return) or nested chardata
    (`["Tere, ", ~c"maailm"]`). Returns `:error` for invalid UTF-8, or a
    code point that is not a character. No byte order mark is added.

    An Elixir string is already its UTF-8 bytes, so it comes back as it is:
    this function matters for charlists and chardata, and for checking text
    of unknown origin.

        iex> SetmyInfo.Commons.String.Operations.text_to_binary("Hello World!")
        {:ok, "Hello World!"}

        iex> SetmyInfo.Commons.String.Operations.text_to_binary(~c"Tšau")
        {:ok, <<84, 197, 161, 97, 117>>}

        iex> SetmyInfo.Commons.String.Operations.text_to_binary(<<0xFF>>)
        :error
    """
    @spec text_to_binary(String.t() | charlist() | IO.chardata()) :: {:ok, binary()} | :error
    def text_to_binary(text) when is_binary(text) or is_list(text) do
        case :unicode.characters_to_binary(text) do
            binary when is_binary(binary) -> {:ok, binary}
            _invalid_or_incomplete -> :error
        end
    rescue
        ArgumentError -> :error
    end

    @doc """
    `text_to_binary/1` that returns the bytes themselves, or raises
    `ArgumentError` for invalid UTF-8 or a code point that is not a
    character.

        iex> SetmyInfo.Commons.String.Operations.text_to_binary!(~c"Tere")
        "Tere"
    """
    @spec text_to_binary!(String.t() | charlist() | IO.chardata()) :: binary()
    def text_to_binary!(text) do
        case text_to_binary(text) do
            {:ok, binary} -> binary
            :error -> raise ArgumentError, "text is not valid UTF-8 or contains an invalid code point"
        end
    end

    @doc """
    The bytes written as hex text: `{:ok, binary}`, or `:error` for text that
    is not hex (an odd number of digits, another character). Upper and lower
    case are both accepted and whitespace around and inside is ignored, so a
    key from YAML or a wrapped `xxd -p` dump decodes as it is.

        iex> SetmyInfo.Commons.String.Operations.hex_to_binary("cafe00")
        {:ok, <<0xCA, 0xFE, 0x00>>}

        iex> SetmyInfo.Commons.String.Operations.hex_to_binary("CA FE\\n00")
        {:ok, <<0xCA, 0xFE, 0x00>>}

        iex> SetmyInfo.Commons.String.Operations.hex_to_binary("caf")
        :error
    """
    @spec hex_to_binary(String.t()) :: {:ok, binary()} | :error
    def hex_to_binary(text) when is_binary(text),
        do: text |> without_whitespace() |> Base.decode16(case: :mixed)

    @doc "`hex_to_binary/1` that returns the bytes, or raises `ArgumentError`."
    @spec hex_to_binary!(String.t()) :: binary()
    def hex_to_binary!(text), do: ok!(hex_to_binary(text), "text is not hex")

    @doc """
    The bytes written as base64 text: `{:ok, binary}`, or `:error`. Both
    alphabets are accepted - standard (`+/`, RFC 4648 section 4, PEM, YAML
    `!!binary`) and URL-safe (`-_`, section 5, JWT) - with or without `=`
    padding, and whitespace (line breaks) is ignored.

        iex> SetmyInfo.Commons.String.Operations.base64_to_binary("yv4A")
        {:ok, <<0xCA, 0xFE, 0x00>>}

        iex> SetmyInfo.Commons.String.Operations.base64_to_binary("-_8")
        {:ok, <<0xFB, 0xFF>>}

        iex> SetmyInfo.Commons.String.Operations.base64_to_binary("not base64!")
        :error
    """
    @spec base64_to_binary(String.t()) :: {:ok, binary()} | :error
    def base64_to_binary(text) when is_binary(text) do
        text = without_whitespace(text)

        with :error <- Base.decode64(text, padding: false) do
            Base.url_decode64(text, padding: false)
        end
    end

    @doc "`base64_to_binary/1` that returns the bytes, or raises `ArgumentError`."
    @spec base64_to_binary!(String.t()) :: binary()
    def base64_to_binary!(text), do: ok!(base64_to_binary(text), "text is not base64")

    @doc """
    Base64 text as lower case hex text of the same bytes: `{:ok, hex}` or
    `:error`. `hex_to_binary/1` turns it into the bytes.

        iex> SetmyInfo.Commons.String.Operations.base64_to_hex("yv4A")
        {:ok, "cafe00"}
    """
    @spec base64_to_hex(String.t()) :: {:ok, String.t()} | :error
    def base64_to_hex(text) do
        with {:ok, binary} <- base64_to_binary(text), do: {:ok, binary_to_hex(binary)}
    end

    @doc "`base64_to_hex/1` that returns the hex text, or raises `ArgumentError`."
    @spec base64_to_hex!(String.t()) :: String.t()
    def base64_to_hex!(text), do: ok!(base64_to_hex(text), "text is not base64")

    @doc """
    The bytes as lower case hex text, the form `hex_to_binary/1` reads.

        iex> SetmyInfo.Commons.String.Operations.binary_to_hex(<<0xCA, 0xFE>>)
        "cafe"
    """
    @spec binary_to_hex(binary()) :: String.t()
    def binary_to_hex(binary) when is_binary(binary), do: Base.encode16(binary, case: :lower)

    @doc """
    The bytes as standard, padded base64 text, the form `base64_to_binary/1`
    reads.

        iex> SetmyInfo.Commons.String.Operations.binary_to_base64(<<0xCA, 0xFE, 0x00>>)
        "yv4A"
    """
    @spec binary_to_base64(binary()) :: String.t()
    def binary_to_base64(binary) when is_binary(binary), do: Base.encode64(binary)

    defp without_whitespace(text), do: String.replace(text, ~r/\s/u, "")

    defp ok!({:ok, value}, _message), do: value
    defp ok!(:error, message), do: raise(ArgumentError, message)
end

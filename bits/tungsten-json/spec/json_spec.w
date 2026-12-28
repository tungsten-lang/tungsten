# tungsten-json contract spec.
#
# Runs the JSON parsing contract against this bit's JSON.parse. The full
# grammar table is spec/core/json_rfc8259_spec.w; the cases here are longer
# than 128 bytes as well as shorter, because an earlier version of the bit
# chose between two parsers by length and the long one accepted almost
# anything.
#
# String literal escapes in Tungsten: `[` and `]` inside a
# double-quoted string trigger `[expr]` interpolation, so JSON
# arrays in fixture strings must be written with `\[` and `\]`.

use spec
use tungsten-json

PADDING = "\"" + "p" * 200 + "\""

# The message JSON.parse raises for `text`, or "accepted".
-> refusal(text)
  begin
    JSON.parse(text)
  rescue e
    return e.to_s
  "accepted"

describe "JSON.parse — contract" ->
  it "parses an empty object" ->
    expect(JSON.parse("{}")).to eq({})

  it "parses an empty array" ->
    expect(JSON.parse("\[\]")).to eq([])

  it "parses a simple object" ->
    expect(JSON.parse("{\"a\":1}")).to eq({"a" => 1})

  it "parses nested arrays" ->
    expect(JSON.parse("\[1,\[2,\[3\]\]\]")).to eq([1, [2, [3]]])

  it "parses nested objects" ->
    expect(JSON.parse("{\"a\":{\"b\":{\"c\":1}}}")).to eq({"a" => {"b" => {"c" => 1}}})

  it "parses booleans and null" ->
    expect(JSON.parse("\[true, false, null\]")).to eq([true, false, nil])

  it "parses numbers" ->
    expect(JSON.parse("\[0, 42, -1, 3.14\]")).to eq([0, 42, -1, ~3.14])

  it "makes every fraction a Float" ->
    numbers = JSON.parse("\[0.1, -2.5, 1234.567891, 0.12345678901234567, 1e3\]")
    expect(numbers.map(-> (n) type(n))).to eq(["Float", "Float", "Float", "Float", "Float"])
    expect(numbers).to eq([~0.1, ~-2.5, ~1234.567891, ~0.12345678901234567, ~1000.0])

  it "keeps large integers exact" ->
    expect(JSON.parse("123456789012345678901234567890").to_s).to eq("123456789012345678901234567890")

  it "parses strings" ->
    expect(JSON.parse("\"hello\"")).to eq("hello")

  it "parses escape sequences" ->
    expect(JSON.parse("\"line\\nbreak\"")).to eq("line\nbreak")

  it "parses an object with mixed values" ->
    s = "{\"name\":\"Alice\",\"age\":30,\"tags\":\[\"admin\",\"user\"\],\"active\":true,\"nick\":null}"
    expected = {
      "name"   => "Alice",
      "age"    => 30,
      "tags"   => ["admin", "user"],
      "active" => true,
      "nick"   => nil
    }
    expect(JSON.parse(s)).to eq(expected)

  it "parses a long document" ->
    expect(JSON.parse("\[" + PADDING + ", {\"a\" : \[\]} \] ")).to eq(["p" * 200, {"a" => []}])

describe "JSON.parse — rejection" ->
  it "names the byte offset in a short document" ->
    expect(refusal("1 2")).to eq("JSON.parse: unexpected input after the value at byte 2")
    expect(refusal("nul")).to eq("JSON.parse: invalid literal at byte 0")
    expect(refusal("01")).to eq("JSON.parse: leading zero in number at byte 0")
    expect(refusal("1.")).to eq("JSON.parse: expected a digit after '.' at byte 2")

  it "names the byte offset in a long document" ->
    expect(refusal("\[" + PADDING + "\] x")).to eq("JSON.parse: unexpected input after the value at byte 205")
    expect(refusal("\[" + PADDING + ",\]")).to eq("JSON.parse: expected a value at byte 204")
    expect(refusal("\[" + PADDING + " 1\]")).to eq("JSON.parse: expected ',' or '\]' in array at byte 204")
    expect(refusal("\[" + PADDING + ",nul\]")).to eq("JSON.parse: invalid literal at byte 204")
    expect(refusal("\[" + PADDING)).to eq("JSON.parse: unterminated array at byte 203")
    expect(refusal("{" + PADDING + "=1}")).to eq("JSON.parse: expected ':' in object at byte 203")

spec_summary

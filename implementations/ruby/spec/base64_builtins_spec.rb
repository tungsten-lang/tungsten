RSpec.describe "Base64 builtins" do
  it "decodes both alphabets to bytes and round-trips binary data" do
    result = Tungsten::Interpreter.new.run(<<~W)
      a = base64_decode("APv/")
      b = base64url_decode("APv_")
      [a, b, a[0], b[2], base64_encode(b), base64url_encode(a), base64_encode("ab")]
    W

    bytes = Tungsten::ByteArray.new([0, 251, 255])
    expect(result).to eq([bytes, bytes, 0, 255, "APv/", "APv_", "YWI="])
  end
end

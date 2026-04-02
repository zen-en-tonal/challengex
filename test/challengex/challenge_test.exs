defmodule Challengex.ChallengeTest do
  use ExUnit.Case, async: true

  alias Challengex.Challenge

  @secret "test_secret"

  test "issue/2 returns a Challenge struct" do
    challenge = Challenge.issue(@secret)
    assert %Challenge{} = challenge
    assert %Challengex.Puzzle{} = challenge.puzzle
    assert byte_size(challenge.mac) == 16
  end

  test "encode_base64 / decode_base64 round-trip" do
    challenge = Challenge.issue(@secret, difficulty: 10, k: 1, ttl: 60)
    b64 = Challenge.encode_base64(challenge)
    assert {:ok, decoded} = Challenge.decode_base64(b64)
    assert decoded.puzzle == challenge.puzzle
    assert decoded.mac == challenge.mac
  end

  test "verify_mac/2 succeeds with correct secret" do
    challenge = Challenge.issue(@secret)
    assert {:ok, _} = Challenge.verify_mac(challenge, [@secret])
  end

  test "verify_mac/2 succeeds with rotated secrets (second in list)" do
    challenge = Challenge.issue(@secret)
    assert {:ok, _} = Challenge.verify_mac(challenge, ["old_secret", @secret])
  end

  test "verify_mac/2 fails with wrong secret" do
    challenge = Challenge.issue(@secret)
    assert {:error, :bad_mac} = Challenge.verify_mac(challenge, ["wrong"])
  end

  test "decode_base64/1 returns error for garbage input" do
    assert {:error, :invalid_challenge} = Challenge.decode_base64("not_base64!!!")
    assert {:error, :invalid_challenge} = Challenge.decode_base64(Base.encode64("short"))
  end
end

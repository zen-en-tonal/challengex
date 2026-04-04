defmodule Challengex.ReceiptTest do
  use ExUnit.Case, async: true

  alias Challengex.Receipt

  @secret "receipt_test_secret"

  test "issue/4 returns a Receipt struct with correct fields" do
    receipt = Receipt.issue(20, 2, ttl: 120)
    assert receipt.version == 1
    assert receipt.difficulty == 20
    assert receipt.k == 2
    assert receipt.issued_at <= System.os_time(:second)
    assert receipt.expires_at > System.os_time(:second)
    assert is_integer(receipt.token_nonce)
  end

  test "encode_base64 + verify_base64 round-trip" do
    receipt = Receipt.issue(20, 1)
    b64 = Receipt.encode_base64(receipt, @secret)
    assert {:ok, decoded} = Receipt.verify_base64(b64, [@secret])
    assert decoded.difficulty == receipt.difficulty
    assert decoded.k == receipt.k
    assert decoded.issued_at == receipt.issued_at
    assert decoded.expires_at == receipt.expires_at
    assert decoded.token_nonce == receipt.token_nonce
  end

  test "verify_base64 succeeds with key rotation" do
    receipt = Receipt.issue(10, 1)
    b64 = Receipt.encode_base64(receipt, @secret)
    assert {:ok, _} = Receipt.verify_base64(b64, ["old_secret", @secret])
  end

  test "verify_base64 fails with wrong secret" do
    receipt = Receipt.issue(10, 1)
    b64 = Receipt.encode_base64(receipt, @secret)
    assert {:error, :bad_mac} = Receipt.verify_base64(b64, ["wrong"])
  end

  test "verify_base64 fails for expired receipt" do
    receipt = Receipt.issue(10, 1, ttl: -1)
    b64 = Receipt.encode_base64(receipt, @secret)
    assert {:error, :expired} = Receipt.verify_base64(b64, [@secret])
  end

  test "verify_base64 detects tampered payload" do
    receipt = Receipt.issue(10, 1)
    <<_first::8, rest::binary>> = Receipt.encode(receipt, @secret)
    tampered = Base.encode64(<<0xFF, rest::binary>>)
    assert {:error, _} = Receipt.verify_base64(tampered, [@secret])
  end

  test "verify_base64 returns error for garbage input" do
    assert {:error, :invalid_receipt} = Receipt.verify_base64("!!!notbase64", [@secret])
    assert {:error, :invalid_receipt} = Receipt.verify_base64(Base.encode64("short"), [@secret])
  end

  test "extend_expires/2 increases expires_at by given seconds" do
    receipt = Receipt.issue(10, 1, ttl: 60)
    extended = Receipt.extend_expires(receipt, 120)
    assert extended.expires_at == receipt.expires_at + 120
    b64 = Receipt.encode_base64(extended, @secret)
    assert {:ok, _} = Receipt.verify_base64(b64, [@secret])
  end

  test "disable/1 makes receipt fail verification" do
    receipt = Receipt.issue(10, 1)
    disabled = Receipt.disable(receipt)
    assert disabled.expires_at == 0
    b64 = Receipt.encode_base64(disabled, @secret)
    assert {:error, :expired} = Receipt.verify_base64(b64, [@secret])
  end

  test "two issues produce different token_nonces" do
    r1 = Receipt.issue(10, 1)
    r2 = Receipt.issue(10, 1)
    refute r1.token_nonce == r2.token_nonce
  end

  # ── scope ───────────────────────────────────────────────────────────────────

  test "scoped encode/verify round-trip succeeds with matching scope" do
    receipt = Receipt.issue(20, 1)
    b64 = Receipt.encode_base64(receipt, @secret, "bot")
    assert {:ok, _} = Receipt.verify_base64(b64, [@secret], "bot")
  end

  test "receipt signed with one scope is rejected by a different scope" do
    receipt = Receipt.issue(20, 1)
    b64 = Receipt.encode_base64(receipt, @secret, "bot")
    assert {:error, :bad_mac} = Receipt.verify_base64(b64, [@secret], "abuse")
  end

  test "scoped receipt is rejected by unscoped verifier" do
    receipt = Receipt.issue(20, 1)
    b64 = Receipt.encode_base64(receipt, @secret, "bot")
    assert {:error, :bad_mac} = Receipt.verify_base64(b64, [@secret])
  end

  test "unscoped receipt is rejected by scoped verifier" do
    receipt = Receipt.issue(20, 1)
    b64 = Receipt.encode_base64(receipt, @secret)
    assert {:error, :bad_mac} = Receipt.verify_base64(b64, [@secret], "bot")
  end
end

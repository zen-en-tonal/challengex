defmodule ChallengexTest do
  use ExUnit.Case, async: true

  test "issue_challenge/2 returns a base64 string" do
    b64 = Challengex.issue_challenge("secret", difficulty: 10, k: 1, ttl: 60)
    assert is_binary(b64)
    assert {:ok, _} = Base.decode64(b64)
  end

  test "verify/3 accepts a single binary secret" do
    # verify end-to-end at difficulty 1 is covered in VerifierTest;
    # here we just check the single-secret arity dispatches correctly
    result = Challengex.verify("bad", "bad", "secret")
    assert {:error, _} = result
  end
end

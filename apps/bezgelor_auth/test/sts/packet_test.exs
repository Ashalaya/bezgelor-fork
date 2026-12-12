defmodule BezgelorAuth.Sts.PacketTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorAuth.Sts.Packet

  describe "parse_request/1" do
    test "parses a valid STS request" do
      request = "POST /Sts/Connect STS/1.0\r\nl:0\r\ns:1\r\n\r\n"

      assert {:ok, packet, ""} = Packet.parse_request(request)
      assert packet.method == "POST"
      assert packet.uri == "/Sts/Connect"
      assert packet.protocol == "STS/1.0"
      assert packet.headers["l"] == "0"
      assert packet.headers["s"] == "1"
      assert packet.body == ""
    end

    test "parses request with body" do
      body = "<LoginName>test@example.com</LoginName>"
      request = "POST /Auth/LoginStart STS/1.0\r\nl:#{byte_size(body)}\r\ns:2\r\n\r\n#{body}"

      assert {:ok, packet, ""} = Packet.parse_request(request)
      assert packet.method == "POST"
      assert packet.uri == "/Auth/LoginStart"
      assert packet.body == body
    end

    test "returns incomplete for partial request" do
      partial = "POST /Sts/Connect STS/1.0\r\nl:0"

      assert {:incomplete, ^partial} = Packet.parse_request(partial)
    end

    test "handles remaining data after packet" do
      request = "POST /Sts/Connect STS/1.0\r\nl:0\r\ns:1\r\n\r\nPOST /Sts/Ping"

      assert {:ok, packet, remaining} = Packet.parse_request(request)
      assert packet.uri == "/Sts/Connect"
      assert remaining == "POST /Sts/Ping"
    end
  end

  describe "parse_request/2 limits" do
    @limits [max_header_bytes: 64, max_body_bytes: 100]

    test "a header section over the limit with no end is refused" do
      data = "POST /Sts/Connect STS/1.0\r\n" <> String.duplicate("x", 64)
      assert {:error, :header_too_large} = Packet.parse_request(data, @limits)
    end

    test "a header section under the limit waits for more" do
      data = "POST /Sts/Connect STS/1.0\r\nl:0"
      assert {:incomplete, ^data} = Packet.parse_request(data, @limits)
    end

    test "a complete header section over the limit is refused" do
      data = "POST /Sts/Connect STS/1.0\r\nl:0\r\nx:#{String.duplicate("y", 64)}\r\n\r\n"
      assert {:error, :header_too_large} = Packet.parse_request(data, @limits)
    end

    test "a body length over the limit is refused on the header, before the body arrives" do
      data = "POST /Auth/LoginStart STS/1.0\r\nl:101\r\ns:1\r\n\r\n"
      assert {:error, :body_too_large} = Packet.parse_request(data, @limits)
    end

    test "a body of exactly the limit is accepted" do
      body = String.duplicate("b", 100)
      data = "POST /Auth/LoginStart STS/1.0\r\nl:100\r\ns:1\r\n\r\n" <> body
      assert {:ok, %Packet{body: ^body}, ""} = Packet.parse_request(data, @limits)
    end

    test "a body length that is not a number is refused, without raising" do
      for bad <- ["abc", "-5", "", "12abc", " 7", "99999999999999999999999"] do
        data = "POST /Auth/LoginStart STS/1.0\r\nl:#{bad}\r\ns:1\r\n\r\n"

        assert {:error, reason} = Packet.parse_request(data, @limits)
        assert reason in [:invalid_content_length, :body_too_large]
      end
    end

    test "a bad body length is refused without limits too" do
      data = "POST /Auth/LoginStart STS/1.0\r\nl:abc\r\ns:1\r\n\r\n"
      assert {:error, :invalid_content_length} = Packet.parse_request(data)
    end
  end

  describe "ok_response/2" do
    test "builds a valid OK response" do
      response = Packet.ok_response("1", "test body")

      # NexusForever uses double space before status message
      assert response =~ "STS/1.0 200  OK\r\n"
      # Length includes trailing newline added by build_response
      assert response =~ "l:10\r\n"
      assert response =~ "s:1R\r\n"
      assert response =~ "test body"
    end

    test "builds response with empty body" do
      response = Packet.ok_response("42", "")

      assert response =~ "STS/1.0 200  OK\r\n"
      # Empty body still gets trailing newline
      assert response =~ "l:1\r\n"
      assert response =~ "s:42R\r\n"
    end
  end

  describe "error_response/3" do
    test "builds error response" do
      response = Packet.error_response("1", 400, "Bad Request")

      assert response =~ "STS/1.0 400  Bad Request\r\n"
      assert response =~ "s:1R\r\n"
    end

    test "builds 401 unauthorized response with error code" do
      response = Packet.error_response("5", 401, "Unauthorized")

      assert response =~ "STS/1.0 401  Unauthorized\r\n"
      assert response =~ "s:5R\r\n"
      # Should include XML error body with InvalidAccountNameOrPassword code
      assert response =~ "<Error code=\"3002\""
    end

    test "builds 403 forbidden response with error code" do
      response = Packet.error_response("6", 403, "Forbidden")

      assert response =~ "STS/1.0 403  Forbidden\r\n"
      # 403 also maps to InvalidAccountNameOrPassword for banned/suspended accounts
      assert response =~ "<Error code=\"3002\""
    end
  end
end

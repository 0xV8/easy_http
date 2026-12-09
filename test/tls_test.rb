# frozen_string_literal: true

require_relative 'test_helper'

class TlsTest < EasyHttpTest
  def secure_server(identity = Tls.identity)
    start_server(tls: identity) { |_request| OK_REPLY }
  end

  def verifying_client
    EasyHttpMaker::Client.new(ca_file: Tls.ca_file)
  end

  def test_EH_40_EH_A2_https_urls_really_use_tls
    server = secure_server
    response = verifying_client.get(server.url('/secure'))
    assert_equal 200, response.status
    assert_equal 'https', URI(response.url).scheme
    assert_equal '/secure', last_request(server).path
  end

  def test_EH_A2_plain_http_to_a_tls_port_fails
    server = secure_server
    assert_raises(EasyHttpMaker::ConnectionError) { verifying_client.get(server.url('/').sub('https', 'http')) }
  end

  def test_EH_A2_tls_to_a_plain_port_fails_in_the_handshake
    plain = TCPServer.new('127.0.0.1', 0)
    acceptor = Thread.new do
      socket = plain.accept
      socket.write("HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\n\r\n")
      socket.close
    end
    error = assert_raises(EasyHttpMaker::ConnectionError) do
      verifying_client.get("https://127.0.0.1:#{plain.addr[1]}/")
    end
    assert_kind_of OpenSSL::SSL::SSLError, error.original
    acceptor.join
    plain.close
  end

  def test_EH_40_unknown_ca_is_refused
    server = secure_server
    error = assert_raises(EasyHttpMaker::ConnectionError) { EasyHttpMaker::Client.new.get(server.url) }
    assert_kind_of OpenSSL::SSL::SSLError, error.original
    assert_empty server.requests
  end

  def test_EH_40_certificate_from_another_ca_is_refused
    server = secure_server(Tls.untrusted_identity)
    assert_raises(EasyHttpMaker::ConnectionError) { verifying_client.get(server.url) }
  end

  def test_EH_40_certificate_for_another_host_is_refused
    server = secure_server(Tls.mismatched_identity)
    error = assert_raises(EasyHttpMaker::ConnectionError) { verifying_client.get(server.url) }
    assert_kind_of OpenSSL::SSL::SSLError, error.original
  end

  def test_EH_40_ca_path_is_honoured
    server = secure_server
    assert_equal 200, EasyHttpMaker::Client.new(ca_path: Tls.ca_path).get(server.url).status
  end

  def test_EH_40_ca_file_accepts_non_string_paths
    server = secure_server
    path = Struct.new(:to_s).new(Tls.ca_file)
    assert_equal 200, EasyHttpMaker::Client.new(ca_file: path).get(server.url).status
  end
end

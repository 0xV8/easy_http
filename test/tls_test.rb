# frozen_string_literal: true

require 'fileutils'
require 'tmpdir'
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
    join_bounded(acceptor)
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

  def store_of(client)
    client.instance_variable_get(:@transport).instance_variable_get(:@cert_store)
  end

  def test_EH_46_the_ca_store_is_built_once_and_used_for_every_connection
    server = secure_server
    copy = File.join(Dir.mktmpdir, 'ca.pem')
    FileUtils.cp(Tls.ca_file, copy)
    client = EasyHttpMaker::Client.new(ca_file: copy)
    store = store_of(client)
    assert_kind_of OpenSSL::X509::Store, store
    File.delete(copy)
    3.times { assert_equal 200, client.get(server.url).status }
    assert_same store, store_of(client)
    assert_equal 3, server.requests.length
  end

  def test_EH_46_without_ca_options_the_default_store_is_used
    assert_nil store_of(EasyHttpMaker::Client.new)
  end

  def test_EH_46_ca_path_builds_a_store_too
    assert_kind_of OpenSSL::X509::Store, store_of(EasyHttpMaker::Client.new(ca_path: File.dirname(Tls.ca_file)))
  end

  def test_EH_46_unreadable_ca_options_raise_at_construction
    garbage = File.join(Dir.mktmpdir, 'junk.pem')
    File.write(garbage, 'not a certificate')
    [
      { ca_file: '/nonexistent/ca.pem' }, { ca_path: '/nonexistent/dir' }, { ca_file: garbage },
      { ca_path: garbage }
    ].each do |options|
      assert_raises(ArgumentError, options.inspect) { EasyHttpMaker::Client.new(**options) }
    end
  end

  UNPRIVILEGED = 65_534

  # As root the directory's own mode is ignored, so the same check also runs in a
  # forked child that drops to an unprivileged user. Returns whether it was refused.
  def refused_for_unprivileged_user?(dir)
    pid = fork do
      begin
        # Supplementary groups survive change_privilege; drop them so group access cannot grant entry.
        Process.groups = []
        Process::GID.change_privilege(UNPRIVILEGED)
        Process::UID.change_privilege(UNPRIVILEGED)
        exit!(3) unless Process.groups.empty?
        EasyHttpMaker::Client.new(ca_path: dir)
        exit!(1)
      rescue ArgumentError
        exit!(0)
      rescue StandardError
        exit!(2)
      end
    end
    wait_for_child(pid).exitstatus == 0
  end

  def can_drop_privileges?
    Process.uid == 0 && Process.respond_to?(:fork) && Process::UID.respond_to?(:change_privilege)
  end

  # The outcome follows whether this process can really list and search the
  # directory; when it is root (the matrix containers) the child check proves the rule.
  def test_EH_46_a_ca_path_directory_that_cannot_be_listed_raises_at_construction
    [0o000, 0o100, 0o400].each do |mode|
      outer = Dir.mktmpdir
      File.chmod(0o755, outer) # traversable by the unprivileged user
      dir = File.join(outer, 'ca')
      Dir.mkdir(dir)
      # Owned by the unprivileged user, so that its own permission bits decide.
      File.chown(UNPRIVILEGED, UNPRIVILEGED, dir) if can_drop_privileges?
      File.chmod(mode, dir)
      begin
        listable = begin
          Dir.entries(dir)
          File.executable?(dir)
        rescue SystemCallError
          false
        end
        if listable
          assert_kind_of EasyHttpMaker::Client, EasyHttpMaker::Client.new(ca_path: dir), mode.to_s(8)
        else
          assert_raises(ArgumentError, mode.to_s(8)) { EasyHttpMaker::Client.new(ca_path: dir) }
        end
        assert refused_for_unprivileged_user?(dir), "mode #{mode.to_s(8)} refused for an unprivileged user" if can_drop_privileges?
      ensure
        File.chmod(0o700, dir)
        FileUtils.remove_entry(outer)
      end
    end
  end
end

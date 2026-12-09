# frozen_string_literal: true

require_relative 'test_helper'

class ClientConfigTest < EasyHttpTest
  Client = EasyHttpMaker::Client

  def test_EH_10_defaults_are_accepted
    assert_instance_of Client, Client.new
  end

  def test_EH_10_invalid_timeouts_are_rejected
    [:open_timeout, :read_timeout, :write_timeout, :deadline].each do |name|
      [0, -1, '5', Float::NAN, Float::INFINITY, Complex(1, 1), true].each do |value|
        assert_raises(ArgumentError, "#{name}=#{value.inspect}") { Client.new(name => value) }
      end
    end
  end

  def test_EH_10_valid_timeouts_are_accepted
    assert Client.new(open_timeout: 0.5, read_timeout: 2, write_timeout: Rational(1, 2), deadline: 3.5)
  end

  def test_EH_10_max_redirects_must_be_a_non_negative_integer
    [-1, 1.5, '1', nil].each { |value| assert_raises(ArgumentError) { Client.new(max_redirects: value) } }
    assert Client.new(max_redirects: 0)
  end

  def test_EH_10_max_response_bytes_is_positive_or_nil
    [0, -5, 1.5, '10'].each { |value| assert_raises(ArgumentError) { Client.new(max_response_bytes: value) } }
    assert Client.new(max_response_bytes: nil)
    assert Client.new(max_response_bytes: 1)
  end

  def test_EH_10_headers_must_be_a_hash
    assert_raises(ArgumentError) { Client.new(headers: [%w[A b]]) }
  end

  def test_EH_10_client_is_frozen
    assert Client.new.frozen?
  end

  def test_EH_40_there_is_no_option_to_disable_verification
    assert_raises(ArgumentError) { Client.new(verify_mode: 0) }
    assert_raises(ArgumentError) { Client.new(verify: false) }
  end

  def test_EH_71_inspect_shows_limits_and_header_names_only
    client = Client.new(headers: { 'Authorization' => 'Bearer s3cret', 'X-Token' => 'hunter2' }, deadline: 9)
    text = client.inspect
    assert_includes text, 'open_timeout=10'
    assert_includes text, 'read_timeout=30'
    assert_includes text, 'write_timeout=30'
    assert_includes text, 'deadline=9'
    assert_includes text, 'max_redirects=5'
    assert_includes text, 'max_response_bytes=10485760'
    assert_includes text, 'Authorization'
    assert_includes text, 'X-Token'
    refute_includes text, 's3cret'
    refute_includes text, 'hunter2'
  end

  def test_EH_10_EH_A5_client_has_no_shared_mutable_request_state
    assert_empty Client.instance_variables
    assert_empty Client.class_variables
  end

  # EH-71: nothing the gem creates shows header values, userinfo or proxy credentials.
  def test_EH_71_no_internal_object_shows_secrets_in_inspect
    secrets = %w[hdr-s3cret user-s3cret proxy-s3cret]
    server = start_server { |_request| OK_REPLY }
    with_env('http_proxy', 'http://puser:proxy-s3cret@127.0.0.1:1') do
      with_env('no_proxy', '127.0.0.1') do
        client = EasyHttpMaker::Client.new(keep_alive: true, headers: { 'Authorization' => 'Bearer hdr-s3cret' })
        client.get(server.url('/p?token=user-s3cret'), headers: { 'X-Key' => 'user-s3cret' })
        transport = client.instance_variable_get(:@transport)
        policy = client.instance_variable_get(:@policy)
        legacy = EasyHttpMaker.const_get(:LegacyPolicy).new(Net::HTTP::Get)
        session = EasyHttpMaker.const_get(:LegacySession)
        objects = [client, transport, transport.instance_variable_get(:@pool), policy, legacy, session,
                   EasyHttpMaker.const_get(:Pool).new, EasyHttpMaker.const_get(:Policy).new]
        objects.each do |object|
          text = object.inspect
          secrets.each { |secret| refute_includes text, secret, text }
          refute_includes text, 'Bearer'
        end
        assert_match(/idle=1/, transport.instance_variable_get(:@pool).inspect)
        assert_match(/keep_alive=true/, transport.inspect)
      end
    end
  end
end

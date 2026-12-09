# frozen_string_literal: true

require 'openssl'
require 'tmpdir'
require 'fileutils'

# Certificates are generated at runtime; nothing is stored in the repository.
module Tls
  Authority = Struct.new(:key, :cert)
  Identity = Struct.new(:key, :cert)

  module_function

  def new_authority(name = 'easy_http_maker test CA')
    key = OpenSSL::PKey::RSA.new(2048)
    cert = base_certificate(key, "/CN=#{name}", 1)
    factory = OpenSSL::X509::ExtensionFactory.new(cert, cert)
    cert.add_extension(factory.create_extension('basicConstraints', 'CA:TRUE', true))
    cert.add_extension(factory.create_extension('keyUsage', 'keyCertSign,cRLSign', true))
    cert.add_extension(factory.create_extension('subjectKeyIdentifier', 'hash', false))
    cert.sign(key, OpenSSL::Digest::SHA256.new)
    Authority.new(key, cert)
  end

  # A server certificate signed by +authority+ with the given subjectAltName.
  def issue(authority, san = 'IP:127.0.0.1')
    key = OpenSSL::PKey::RSA.new(2048)
    cert = base_certificate(key, '/CN=localhost', 2)
    cert.issuer = authority.cert.subject
    factory = OpenSSL::X509::ExtensionFactory.new(authority.cert, cert)
    cert.add_extension(factory.create_extension('basicConstraints', 'CA:FALSE', true))
    cert.add_extension(factory.create_extension('keyUsage', 'digitalSignature,keyEncipherment', true))
    cert.add_extension(factory.create_extension('subjectAltName', san, false))
    cert.sign(authority.key, OpenSSL::Digest::SHA256.new)
    Identity.new(key, cert)
  end

  def base_certificate(key, subject, serial)
    cert = OpenSSL::X509::Certificate.new
    cert.version = 2
    cert.serial = serial
    cert.subject = OpenSSL::X509::Name.parse(subject)
    cert.issuer = cert.subject
    cert.public_key = key.public_key
    cert.not_before = Time.now - 3600
    cert.not_after = Time.now + 3600
    cert
  end

  def authority
    @authority ||= new_authority
  end

  def identity
    @identity ||= issue(authority)
  end

  # A server certificate whose name does not match 127.0.0.1.
  def mismatched_identity
    @mismatched_identity ||= issue(authority, 'IP:10.9.8.7')
  end

  # A CA that signed nothing the tests trust.
  def untrusted_identity
    @untrusted_identity ||= issue(new_authority('untrusted CA'))
  end

  def scratch_dir
    @scratch_dir ||= Dir.mktmpdir('easy_http_maker_tls').tap do |dir|
      at_exit { FileUtils.remove_entry(dir) }
    end
  end

  # PEM file holding the CA certificate, usable as ca_file.
  def ca_file
    @ca_file ||= File.join(scratch_dir, 'ca.pem').tap { |path| File.write(path, authority.cert.to_pem) }
  end

  # Directory with the CA stored under its subject hash, usable as ca_path.
  def ca_path
    @ca_path ||= File.join(scratch_dir, 'capath').tap do |dir|
      Dir.mkdir(dir)
      name = format('%08x.0', authority.cert.subject.hash)
      File.write(File.join(dir, name), authority.cert.to_pem)
    end
  end

  # RFC 7919 ffdhe2048. Ruby 2.0 prints "using default DH parameters." under -w when a server
  # context has none, so the test servers always carry fixed ones (parsed once).
  FFDHE2048 = <<-PEM
-----BEGIN DH PARAMETERS-----
MIIBCAKCAQEA//////////+t+FRYortKmq/cViAnPTzx2LnFg84tNpWp4TZBFGQz
+8yTnc4kmz75fS/jY2MMddj2gbICrsRhetPfHtXV/WVhJDP1H18GbtCFY2VVPe0a
87VXE15/V8k1mE8McODmi3fipona8+/och3xWKE2rec1MKzKT0g6eXq8CrGCsyT7
YdEIqUuyyOP7uWrat2DX9GgdT0Kj3jlN9K5W7edjcrsZCwenyO4KbXCeAvzhzffi
7MA0BM0oNC9hkXL+nOmFg/+OTxIy7vKBg8P+OxtMb61zO7X8vC7CIAXFjvGDfRaD
ssbzSibBsu/6iGtCOGEoXJf//////////wIBAg==
-----END DH PARAMETERS-----
PEM

  def dh_parameters
    @dh_parameters ||= OpenSSL::PKey::DH.new(FFDHE2048)
  end

  def server_context(identity)
    context = OpenSSL::SSL::SSLContext.new
    context.cert = identity.cert
    context.key = identity.key
    dh = dh_parameters
    context.tmp_dh_callback = proc { dh } if context.respond_to?(:tmp_dh_callback=)
    context
  end
end

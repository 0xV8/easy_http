# frozen_string_literal: true

require_relative '../test_helper'

# Opt-in checks against the public internet: rake live (EASY_HTTP_MAKER_LIVE=1).
class PublicSitesTest < EasyHttpTest
  def setup
    skip 'set EASY_HTTP_MAKER_LIVE=1 to run live checks' unless ENV['EASY_HTTP_MAKER_LIVE'] == '1'
  end

  def test_EH_90_https_with_system_certificates
    response = EasyHttpMaker::Client.new.get('https://example.com')
    assert_equal 200, response.status
  end

  def test_EH_90_http_redirects_to_https
    response = EasyHttpMaker::Client.new.get('http://github.com')
    assert_equal 'https://github.com/', response.url
    assert_equal 200, response.status
  end
end

# frozen_string_literal: true

require_relative 'test_helper'

class ErrorsTest < EasyHttpTest
  def test_EH_70_hierarchy
    {
      EasyHttpMaker::InvalidURLError => EasyHttpMaker::Error,
      EasyHttpMaker::ConnectionError => EasyHttpMaker::Error,
      EasyHttpMaker::TimeoutError => EasyHttpMaker::ConnectionError,
      EasyHttpMaker::RedirectError => EasyHttpMaker::Error,
      EasyHttpMaker::TooManyRedirects => EasyHttpMaker::RedirectError,
      EasyHttpMaker::ResponseTooLarge => EasyHttpMaker::Error,
      EasyHttpMaker::ParseError => EasyHttpMaker::Error,
      EasyHttpMaker::HTTPError => EasyHttpMaker::Error,
      EasyHttpMaker::ClientError => EasyHttpMaker::HTTPError,
      EasyHttpMaker::ServerError => EasyHttpMaker::HTTPError
    }.each { |klass, parent| assert_equal parent, klass.superclass, klass.name }
    assert_equal StandardError, EasyHttpMaker::Error.superclass
  end

  def test_EH_70_original_is_kept
    cause = RuntimeError.new('low level')
    error = EasyHttpMaker::ConnectionError.new('wrapped', cause)
    assert_same cause, error.original
    assert_equal 'wrapped', error.message
    assert_nil EasyHttpMaker::Error.new('plain').original
  end

  def test_EH_70_http_error_exposes_response
    response = Object.new
    error = EasyHttpMaker::ClientError.new('nope', response)
    assert_same response, error.response
    assert_nil EasyHttpMaker::ServerError.new('x').response
  end
end

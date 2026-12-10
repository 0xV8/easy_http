# frozen_string_literal: true

# Compatibility entry point: loads the gem, the deprecated EASY_HTTP facade and
# the names and require paths of 0.0.1.
require 'json'
require 'net/http'
require 'uri'

# 0.0.1 loaded cgi. Ruby 4.0 ships only cgi/escape (and warns when `cgi` is
# required), so the whole library is loaded where cgi/core.rb exists on the
# load path, the escape part otherwise (data-driven, no version check).
module EasyHttpMaker
  CGI_FEATURES = [['cgi/core.rb', 'cgi'], [nil, 'cgi/escape']].freeze
  private_constant :CGI_FEATURES
  cgi_feature = CGI_FEATURES.find do |probe, _|
    probe.nil? || $LOAD_PATH.any? { |dir| File.exist?(File.join(dir, probe)) }
  end.last
  require cgi_feature
end

require_relative 'easy_http_maker'
require_relative 'easy_http_maker/legacy'

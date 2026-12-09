# frozen_string_literal: true

require_relative 'easy_http_maker/version'
require_relative 'easy_http_maker/errors'
require_relative 'easy_http_maker/response'
require_relative 'easy_http_maker/client'

# Small, safe HTTP client. Module-level helpers use a default Client.
module EasyHttpMaker
  def self.get(url, query: nil, headers: {})
    Client.new.get(url, query: query, headers: headers)
  end

  def self.head(url, query: nil, headers: {})
    Client.new.head(url, query: query, headers: headers)
  end

  def self.delete(url, query: nil, headers: {})
    Client.new.delete(url, query: query, headers: headers)
  end

  def self.options(url, query: nil, headers: {})
    Client.new.options(url, query: query, headers: headers)
  end

  def self.post(url, query: nil, headers: {}, json: nil, form: nil, body: nil)
    Client.new.post(url, query: query, headers: headers, json: json, form: form, body: body)
  end

  def self.put(url, query: nil, headers: {}, json: nil, form: nil, body: nil)
    Client.new.put(url, query: query, headers: headers, json: json, form: form, body: body)
  end

  def self.patch(url, query: nil, headers: {}, json: nil, form: nil, body: nil)
    Client.new.patch(url, query: query, headers: headers, json: json, form: form, body: body)
  end

  def self.request(method, url, query: nil, headers: {}, json: nil, form: nil, body: nil)
    Client.new.request(method, url, query: query, headers: headers, json: json, form: form, body: body)
  end
end

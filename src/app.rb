require 'sinatra'
require 'sinatra/json'
require 'json'
require 'uri'

require_relative 'lib/cache'
require_relative 'lib/pdf'
require_relative 'lib/data'

enable :logging
set :bind, ENV['HOST'] if ENV['HOST']
set :port, ENV['PORT'].to_i if ENV['PORT']

CACHE = Mu::Cache.new :max_size => 128, :max_time => 30.0
CACHE_MUTEX = Mutex.new
DATA = Charred::Data.new.data

get '/' do
  erb :index
end

get '/list_chars/:user' do
  "{}"
end

get /\/([\w]+)_partial/ do
  partial = params['captures'].first
  erb "partials/#{partial}".to_sym
end

get '/namegen/:gender' do
  if params['gender'] == 'female'
    ['Ada', 'Belle', 'Carmen', 'Desdemona', 'Edie'].sample
  elsif params['gender'] == 'male'
    ['Agamemnon', 'Beren', 'Cadwalader', 'Dro', 'Edgar'].sample
  end
end

get '/skills' do
  json DATA[:skills]
end

get '/traits' do
  json DATA[:traits]
end

get '/lifepaths/:stock' do
  if DATA[:stocks].include? params['stock']
    json DATA[:lifepaths][params['stock']]
  else
    404
  end
end

get '/starting_stat_pts/:stock' do
  if DATA[:stocks].include? params['stock']
    json DATA[:stat_pts][params['stock']]
  else
    404
  end
end

get '/resources/:stock' do
  if DATA[:stocks].include? params['stock']
    json DATA[:resources][params['stock']]
  else
    404
  end
end

post '/charsheet' do
  request.body.rewind
  raw = request.body.read(16 * 1024).to_s
  data = JSON.parse(raw)
  key = "char-#{Time.now.strftime('%Y%m%d%H%M%S%L')}-#{rand(1...10000)}"
  CACHE_MUTEX.synchronize { CACHE.store key, data }

  filename = URI.encode_www_form_component("#{data['name']} Character Sheet.pdf")
  "/get_file?file=#{key}&download_name=#{filename}"
end

post '/upload_charfile' do
  data = params['charfile']['tempfile'].read
  erb '<html><body><pre><%= char %></pre></body></html>', :locals => {:char => data}
end

post '/download_charfile' do
  request.body.rewind  # in case someone already read it
  raw = request.body.read(16 * 1024).to_s
  data = JSON.parse(raw)
  key = "char-#{Time.now.strftime('%Y%m%d%H%M%S%L')}-#{rand(1...10000)}"
  CACHE_MUTEX.synchronize { CACHE.store key, data }

  filename = URI.encode_www_form_component("#{data['name']} Character Sheet.char")
  "/get_file?file=#{key}&download_name=#{filename}"
end

get '/get_file' do
  data = nil
  if params['download_name'].to_s.match?(/\.pdf\z/)
    content_type 'application/pdf'
    data = CACHE_MUTEX.synchronize { CACHE.delete(params['file']) }
    if data
      cs = CharSheet.new(data)
      data = cs.render(logger, DATA)
    end
  else
    content_type 'application/octet-stream'
    cached = CACHE_MUTEX.synchronize { CACHE.delete(params['file']) }
    data = JSON.dump(cached)
  end
  attachment params['download_name']
  data
end
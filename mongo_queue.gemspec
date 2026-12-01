require_relative "lib/mongo_queue/version"

Gem::Specification.new do |spec|
  spec.name = "mongo_queue"
  spec.version = MongoQueue::VERSION
  spec.authors = ["asgerb"]
  spec.homepage = "https://github.com/asgerb/mongo_queue"
  spec.summary = "MongoDB-backed Active Job backend"
  spec.description = "An Active Job queue adapter and worker that keep jobs in a MongoDB collection, for applications that already use Mongoid and want background jobs without another service"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"

  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["source_code_uri"] = spec.homepage

  spec.files = Dir.chdir(File.expand_path(__dir__)) do
    Dir["{app,config,lib}/**/*", "MIT-LICENSE", "Rakefile", "README.md"]
  end

  rails_version = ">= 7.2"
  spec.add_dependency "activejob", rails_version
  spec.add_dependency "railties", rails_version
  spec.add_dependency "mongoid", ">= 8.0"
  spec.add_dependency "concurrent-ruby", ">= 1.2"
end

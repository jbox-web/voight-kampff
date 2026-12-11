# frozen_string_literal: true

module VoightKampff
  class Test
    CRAWLERS_FILENAME = 'crawler-user-agents.json'

    # Guards the one-time lazy load of the crawler data so concurrent first
    # requests don't each parse the list / recompile the regexp. Only ever
    # referenced from the main Ractor: a Mutex is not shareable.
    LOAD_MUTEX = Mutex.new

    # Key of the Ractor-local copy of the crawler data, see .crawler_data.
    RACTOR_KEY = :voight_kampff_crawler_data

    class << self
      # The crawler list and the regexp compiled from it, deeply frozen. The
      # block builds them on first use: the list may live in the host
      # application (Rails.root), unknown when the gem is required.
      #
      # The main Ractor memoizes the value on the class. Any other Ractor reads
      # it from there once it exists, since it is shareable, and otherwise keeps
      # its own copy in Ractor-local storage: it may not write class-level state.
      #
      # In a Rails application that first load has to happen in the main
      # Ractor: it reads Rails.root, which no other Ractor can reach.
      def crawler_data
        return @crawler_data if @crawler_data
        return Ractor.current[RACTOR_KEY] ||= yield if defined?(Ractor) && Ractor.current != Ractor.main

        LOAD_MUTEX.synchronize { @crawler_data ||= yield }
      end
    end

    attr_accessor :user_agent_string

    def initialize(user_agent_string)
      @user_agent_string = user_agent_string
    end

    def agent
      @agent ||= matching_crawler || {}
    end

    def human?
      agent.empty?
    end

    def bot?
      !human?
    end
    alias replicant? bot?

    private

    def lookup_paths
      # These paths should be orderd by priority
      base_paths = []
      base_paths << Rails.root if rails_defined?
      base_paths << VoightKampff.root

      base_paths.map { |p| p.join('config', CRAWLERS_FILENAME) }
    end

    # Extracted so the Rails-absent branch (Rack-only usage) is reachable in
    # tests: the `defined?` keyword can't be stubbed, but this method can.
    def rails_defined?
      !defined?(Rails).nil?
    end

    def preferred_path
      lookup_paths.find { |path| File.exist? path }
    end

    def matching_crawler
      return unless (match = crawler_regexp.match(@user_agent_string))

      # NOTE: MatchData#names lists ALL named groups in the pattern, not only the
      # ones that participated in the match, so we must find the group that
      # actually captured to recover the right crawler index.
      name = match.names.find { |n| match[n] }
      index = name.sub('match', '').to_i
      crawlers[index]
    end

    def crawler_regexp
      crawler_data[:regexp]
    end

    def build_crawler_regexp(list)
      # NOTE: This is admittedly a bit convoluted but the performance gains make it worthwhile
      index = -1
      crawler_patterns = list.map do |c|
        index += 1
        "(?<match#{index}>#{c['pattern']})"
      end.join('|')
      crawler_patterns = "(#{crawler_patterns})"
      Regexp.new(crawler_patterns, Regexp::IGNORECASE)
    rescue RegexpError => e
      raise VoightKampff::Error, "crawler list contains an invalid regexp pattern: #{e.message}"
    end

    def crawlers
      crawler_data[:crawlers]
    end

    def crawler_data
      self.class.crawler_data { build_crawler_data }
    end

    # Deeply frozen so that every Ractor can read the memoized value. JRuby and
    # TruffleRuby have no Ractor: there the data is only frozen at the top.
    def build_crawler_data
      list = load_crawlers
      data = { crawlers: list, regexp: build_crawler_regexp(list) }
      defined?(Ractor) ? Ractor.make_shareable(data) : data.freeze
    end

    def load_crawlers
      path = preferred_path
      if path.nil?
        raise VoightKampff::Error, "crawler list #{CRAWLERS_FILENAME} not found in: #{lookup_paths.join(', ')}"
      end

      JSON.parse(File.read(path))
    rescue JSON::ParserError => e
      raise VoightKampff::Error, "crawler list at #{path} is not valid JSON: #{e.message}"
    end
  end
end

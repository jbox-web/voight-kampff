# frozen_string_literal: true

require 'spec_helper'

# A non-main Ractor can neither read an unshareable constant nor touch class
# variables: the last two examples fail with Ractor::IsolationError as soon as
# the crawler list goes back to being process-wide mutable state.
#
# The list is loaded from the main Ractor first, as a Rails application has to:
# the lookup reads Rails.root, which the dummy application of this suite
# defines and which no other Ractor can reach.
# JRuby and TruffleRuby have no Ractor at all; Ractor#value, which the examples
# running code inside a Ractor rely on, came with Ruby 4.0.
ractor_value = defined?(Ractor) && Ractor.method_defined?(:value)

RSpec.describe 'Ractor compatibility', if: defined?(Ractor) do # rubocop:disable RSpec/DescribeClass
  let(:googlebot) { 'Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)' }
  let(:firefox) { 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:140.0) Gecko/20100101 Firefox/140.0' }

  before { VoightKampff.human?(firefox) }

  around do |example|
    experimental = Warning[:experimental]
    Warning[:experimental] = false
    example.run
  ensure
    Warning[:experimental] = experimental
  end

  it 'exposes a shareable version string' do
    expect(Ractor.shareable?(VoightKampff::VERSION::STRING)).to be(true)
  end

  it 'detects a bot inside a non-main Ractor', if: ractor_value do
    bot = Ractor.new(googlebot) { |user_agent| VoightKampff.bot?(user_agent) }.value

    expect(bot).to be(true)
  end

  it 'detects a human inside a non-main Ractor', if: ractor_value do
    human = Ractor.new(firefox) { |user_agent| VoightKampff.human?(user_agent) }.value

    expect(human).to be(true)
  end
end

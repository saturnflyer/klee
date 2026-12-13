# frozen_string_literal: true

require "test_helper"
require "tmpdir"

class TestHost < Minitest::Spec
  def scan(*sources)
    Dir.mktmpdir("klee-") do |dir|
      sources.each_with_index { |source, i| File.write(File.join(dir, "#{i}.rb"), source) }
      cb = Klee.scan(File.join(dir, "*.rb"), profile: :rails)
      yield cb
    end
  end

  it "resolves lexical mixins in other files and keeps direct consumers distinct" do
    scan(<<~RUBY, <<~RUBY) do |cb|
      raise "never execute application code"
      module Store
        class Order
          include Prices, ::Shared
          include Unknown
          def total = subtotal + self.discount
        end
        class Quote
          include Prices
          include ::Shared
        end
      end
    RUBY
      module Store::Order::Prices
        include Taxes
        def subtotal = tax
      end
      module Store::Prices
        def estimate = 0
      end
      module Store::Shared
      end
      module Shared
        def discount = 1
      end
      module Taxes
        def tax = 2
      end
    RUBY
      host = cb.host("::Store::Order")
      assert_equal %w[Store::Order::Prices Taxes Shared], host.mixins
      assert_equal %w[Store::Order Store::Quote], cb.mixin_consumers["Shared"]
      assert_equal ["Store::Order::Prices"], cb.mixin_consumers["Taxes"]
      assert_equal ["Store::Quote"], cb.mixin_consumers["Store::Prices"]
      assert_equal %w[Shared Store::Prices], cb.host("Store::Quote").mixins
      refute cb.mixin_consumers.key?("Unknown")
      assert_equal %w[discount subtotal tax total], host.definitions.keys.sort
      assert_equal "Store::Order::Prices", host.definitions["subtotal"].owner
      assert_equal "1.rb", File.basename(host.definitions["subtotal"].path)
      assert_equal 3, host.definitions["subtotal"].line
      assert_equal [%w[subtotal tax], %w[total discount], %w[total subtotal]], host.cross_owner_calls
      assert_equal ["total"], host.callers_of(:subtotal)
      assert_raises(ArgumentError) { cb.host("Missing") }
    end
  end

  it "keeps prepends, overrides, reopenings and repeated mixins deterministic" do
    scan(<<~RUBY) do |cb|
      module Early
        def a = 0
        def b = 0
      end
      module Late
        include Early
        def a = 1
        def b = 1
      end
      module Wrapper
        def c = 2
      end
      class Sale
        include Early
        include Late
        prepend Wrapper
        def c = 3
      end
      class Sale
        def b = 3
      end
    RUBY
      host = cb.host("Sale")
      assert_equal %w[Wrapper Late Early], host.mixins
      assert_equal %w[Late Sale Wrapper], host.definitions.values_at("a", "b", "c").map(&:owner)
    end
  end

  it "excludes class methods and nested types from the host" do
    scan(<<~RUBY) do |cb|
      module Tools
        class_methods do
          def build = 1
        end
        Label = ::Data.define(:text) do
          def display = text
        end
        Entry = Struct.new(:id) do
          def number = id
        end
        class Inner
          def compute = other
        end
        def compute = 1
      end
      class Example
        include Tools
        def self.run = 1
        class << self
          def compute = 2
        end
        private
        def other = 0
      end
    RUBY
      host = cb.host(:Example)
      assert_equal %w[compute other], host.definitions.keys.sort
      assert_empty host.calls
      assert_equal ["display"], cb.host("Tools::Label").definitions.keys
      assert_equal ["number"], cb.host("Tools::Entry").definitions.keys
    end
  end

  it "connects shared formal parameters only along local calls, including defaults and blocks" do
    scan(<<~RUBY) do |cb|
      class Route
        include Pricing
        def charge(zone, day:, rush: false)
          calculate(zone, day)
          self.calculate(zone, day)
          carrier.audit(zone, day)
          book
        end
        def book = true
        def audit(zone, day) = nil
        def carrier = nil
      end
      module Pricing
        def calculate(zone, day = nil, rates: defaults)
          rates.map { |rate| price(zone, day, rate) }
        end
        def defaults = []
        def price(zone, day, rate) = rate
      end
    RUBY
      host = cb.host("Route")
      assert_equal ["calculate"], host.callers_of("defaults")
      assert_equal ["charge"], host.callers_of("calculate")
      assert_equal %w[day zone], host.candidates.first.terms
      assert_equal 1, host.candidates.size
      group = host.candidates.first
      assert_equal :parameters, group.kind
      assert_equal %w[calculate charge price], group.members.map(&:name)
      assert_equal [%w[calculate price], %w[charge calculate]], group.calls
      assert_equal %w[book carrier defaults], group.dependencies
      assert_empty host.candidates(min_methods: 4)
      assert_raises(ArgumentError) { host.candidates(min_methods: 1) }
    end
  end

  it "keeps disjoint groups separate and collapses identical groups with three parameters" do
    scan(<<~RUBY) do |cb|
      class Mapper
        def a(x, y, z) = b(x, y, z)
        def b(x, y, z) = c(x, y, z)
        def c(x, y, z) = d(y, z)
        def d(y, z) = nil
        def e(x, y) = f(x, y)
        def f(x, y) = g(x, y)
        def g(x, y) = nil
      end
    RUBY
      groups = cb.host(:Mapper).candidates
      assert_equal [%w[y z], %w[x y], %w[x y z]], groups.map(&:terms)
      assert_equal [%w[a b c d], %w[e f g], %w[a b c]], groups.map { |g| g.members.map(&:name) }
    end
  end

  it "finds state tested across owners with explicit writes and ignores other receivers" do
    scan(<<~RUBY) do |cb|
      class Parcel
        include Delivery
        def open? = status != "closed"
        def ready? = self.status.in?(%w[ready delayed])
        def retry? = carrier.status == "delayed"
        def unrelated = carrier.update!(status: "held")
        def close = update!(status: "closed", **changes)
        def start = self.status = "started"
      end
      module Delivery
        def eta
          case status
          when "delivered" then nil
          end
        end
        def transfer = update_column(:status, "sent")
        def delay = update({"status" => "delayed"})
      end
    RUBY
      host = cb.host("Parcel")
      group = host.candidates.fetch(0)
      assert_equal :state, group.kind
      assert_equal ["status"], group.terms
      assert_equal %w[close delay eta open? ready? start transfer], group.members.map(&:name)
      assert_equal ["status"], host.definitions["close"].writes
      assert_empty host.candidates(min_methods: 4)
    end
  end

  it "tracks instance variables and requires a writer for state findings" do
    scan(<<~RUBY) do |cb|
      class Light
        def initialize = @mode = :off
        def on? = @mode == :on
        def off? = @mode == :off
        def large? = size == :large
        def small? = size == :small
      end
    RUBY
      host = cb.host("Light")
      assert_empty host.candidates
      assert_equal [["@mode"]], host.candidates(min_methods: 2).map(&:terms)
    end
  end

  it "reports parse errors instead of returning partial host results" do
    scan("class Unfinished") do |cb|
      error = assert_raises(Klee::Error) { cb.host("Unfinished") }
      assert_includes error.message, "0.rb:1:"
    end
  end

  it "keeps compact namespaces, factory definitions and dynamic includes separate" do
    scan(<<~RUBY) do |cb|
      module Shop
        module Labels
          def wrong = true
        end
      end
      Labels = Module.new do
        def text = title
      end
      class Shop::Page
        include Labels
        include provider::Labels
        Row = Class.new do
          def extra = 0
        end
        def title = "Page"
      end
    RUBY
      host = cb.host("Shop::Page")
      assert_equal ["Labels"], host.mixins
      assert_equal %w[text title], host.definitions.keys.sort
      assert_equal ["extra"], cb.host("Shop::Page::Row").definitions.keys
    end
  end

  it "does not join calls that only share different pairs along the path" do
    scan(<<~RUBY) do |cb|
      class Checkout
        def first(x, y) = middle(x, y, 0)
        def middle(x, y, z) = last(y, z)
        def last(y, z) = nil
      end
    RUBY
      assert_empty cb.host("Checkout").candidates
    end
  end
end

# frozen_string_literal: true

require "test_helper"
require "tmpdir"

class TestFieldIndex < Minitest::Spec
  it "matches a complete list within each method or constant, across distinct files" do
    Dir.mktmpdir("klee-") do |dir|
      File.write(File.join(dir, "dimensions.rb"), <<~RUBY)
        class Parcel
          DIMENSIONS = %i[width height depth].freeze
          COPY = %w[depth width height]
          def volume
            dimensions(:height, :width, :depth)
          end
        end
      RUBY
      File.write(File.join(dir, "box.rb"), <<~RUBY)
        class Box
          def self.build
            {width: 3, height: 4, depth: 5, color: :tan}
          end
        end
      RUBY
      File.write(File.join(dir, "label.rb"), <<~'RUBY')
        class Label
          def format(row, suffix)
            [row["width#{suffix}"], row["depth#{suffix}"], row["height#{suffix}"]]
          end
        end
      RUBY
      File.write(File.join(dir, "other.rb"), <<~RUBY)
        class Other
          def first = %w[width depth]
          def second = :height
        end
      RUBY

      cb = Klee.scan(File.join(dir, "*.rb"))
      assert_equal 1, cb.shared_fields.size
      group = cb.shared_fields.first
      assert_equal %w[depth height width], group.names
      assert_equal %w[build DIMENSIONS COPY volume format], group.locations.map(&:name)
      assert_equal 2, group.locations.first.line
      assert_empty cb.shared_fields(min_files: 4)
      assert_raises(ArgumentError) { cb.shared_fields(min_files: 1) }
    end
  end

  it "skips dynamic, duplicate, short and free text lists" do
    Dir.mktmpdir("klee-") do |dir|
      3.times do |index|
        File.write(File.join(dir, "#{index}.rb"), <<~RUBY)
          class Item#{index}
            def mixed = [:ruby, :blue, :green, color]
            def duplicates = [:ruby, :ruby, :green]
            def words = %w[ruby green]
            def text = ["not a field", "ruby", "blue", "green"]
          end
        RUBY
      end

      assert_empty Klee.scan(File.join(dir, "*.rb")).shared_fields
    end
  end
end

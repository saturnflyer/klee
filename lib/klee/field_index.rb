# frozen_string_literal: true

module Klee
  # Start with explicit lists, then find methods and constants that use every
  # name in a list. This avoids comparing every method with every other one.
  class FieldIndex < Prism::Visitor
    Location = Data.define(:path, :line, :name)
    Group = Data.define(:names, :locations)

    def initialize(sources)
      @lists = Set.new
      @uses = Hash.new { |h, key| h[key] = Set.new }
      sources.each do |path, root|
        @path = path
        visit(root)
      end
    end

    def groups(min_files:)
      unless min_files.is_a?(Integer) && min_files >= 2
        raise ArgumentError, "min_files must be an integer of at least 2"
      end

      @lists.filter_map do |names|
        matches = @uses.values_at(*names).sort_by(&:size).reduce(:&)
        next if matches.map(&:path).uniq.size < min_files

        Group.new(names, matches.sort_by { |loc| [loc.path, loc.line, loc.name] })
      end.sort_by { |group| [-group.names.size, group.names] }
    end

    def visit_def_node(node)
      within(node) { super }
    end

    def visit_constant_write_node(node)
      within(node) { super }
    end

    def visit_array_node(node)
      if @location && node.elements.size >= 3
        names = node.elements.map { |element| identifier(element) }.uniq
        @lists << names.sort.freeze if names.size >= 3 && !names.include?(nil)
      end
      super
    end

    def visit_string_node(node)
      if @location && (name = identifier(node))
        @uses[name] << @location
      end
    end
    alias_method :visit_symbol_node, :visit_string_node

    private

    def within(node)
      previous = @location
      @location = Location.new(@path, node.location.start_line, node.name.to_s)
      yield
    ensure
      @location = previous
    end

    def identifier(node)
      return unless node.is_a?(Prism::StringNode) || node.is_a?(Prism::SymbolNode)

      node.unescaped if /\A[a-z][a-z0-9_]*\z/.match?(node.unescaped)
    end
  end
end

# frozen_string_literal: true

module Klee
  MethodDefinition = Data.define(:owner, :name, :path, :line, :parameters, :calls, :comparisons, :writes) do
    def self.build(owner, path, node)
      parameters = Array(node.parameters&.compact_child_nodes).filter_map do |param|
        param.name.to_s if param.respond_to?(:name) && param.name
      end
      facts = MethodFacts.new
      facts.visit(node.parameters)
      facts.visit(node.body)
      new(owner, node.name.to_s, path, node.location.start_line, parameters.freeze,
        facts.calls.uniq.freeze, facts.comparisons.uniq.freeze, facts.writes.uniq.freeze)
    end
  end

  # Keep only facts needed for host analysis, without retaining the syntax tree.
  class MethodFacts < Prism::Visitor
    attr_reader :calls, :comparisons, :writes

    def initialize
      @calls = []
      @comparisons = []
      @writes = []
    end

    def visit_call_node(node)
      compare(node.receiver) if %i[== != in?].include?(node.name)
      if local?(node)
        @calls << node.name.to_s
        @writes << node.name.to_s.delete_suffix("=") if node.attribute_write?
        record_updates(node)
      end
      super
    end

    def visit_case_node(node)
      compare(node.predicate)
      super
    end

    def visit_instance_variable_write_node(node)
      @writes << node.name.to_s
      super
    end

    # A nested definition runs with a different method context.
    def visit_def_node(node)
    end

    def visit_singleton_class_node(node)
    end

    private

    def local?(node)
      node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)
    end

    def compare(node)
      case node
      when Prism::InstanceVariableReadNode
        @comparisons << node.name.to_s
      when Prism::CallNode
        @comparisons << node.name.to_s if local?(node) && !node.arguments && !node.block
      end
    end

    def record_updates(node)
      case node.name
      when :update, :update!, :update_columns, :assign_attributes
        Array(node.arguments&.arguments).each do |arg|
          next unless arg.is_a?(Prism::KeywordHashNode) || arg.is_a?(Prism::HashNode)

          arg.elements.each { |pair| record_key(pair.key) if pair.is_a?(Prism::AssocNode) }
        end
      when :update_column, :update_attribute
        record_key(node.arguments&.arguments&.first)
      end
    end

    def record_key(key)
      @writes << key.unescaped if key.is_a?(Prism::SymbolNode) || key.is_a?(Prism::StringNode)
    end
  end
  private_constant :MethodFacts
end

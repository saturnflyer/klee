# frozen_string_literal: true

module Klee
  # Resolve mixins after discovering all declarations. The file containing an
  # include often sorts before the one defining the module it refers to.
  class StructureIndex
    Type = Data.define(:kind, :definitions, :includes, :prepends)
    private_constant :Type

    def initialize(sources)
      @types = {}
      sources.each { |path, root| collect(root, path, []) }
      resolve_mixins
    end

    attr_reader :mixin_consumers

    def host(name)
      raise ArgumentError, "No class or module named #{name} in the scanned files" unless @types.key?(name)

      order = []
      expand(name, Set.new, order)
      definitions = {}
      order.reverse_each { |owner| definitions.merge!(@types.fetch(owner).definitions) }
      Host.new(name, order - [name], definitions)
    end

    private

    # Nesting is lexical. A compact declaration class Shop::Cart does not
    # put Shop itself on the nesting stack for an unqualified include.
    def collect(node, path, nesting)
      owner = nesting.first
      case node
      when Prism::ClassNode, Prism::ModuleNode
        name = constant_name(node.constant_path) or return
        kind = node.is_a?(Prism::ClassNode) ? :class : :module
        nesting = declare(name, kind, nesting)
      when Prism::ConstantWriteNode
        if (kind = factory_kind(node.value))
          nesting = declare(node.name.to_s, kind, nesting)
        end
      when Prism::DefNode
        if owner && !node.receiver
          definition = MethodDefinition.build(owner, path, node)
          @types.fetch(owner).definitions[definition.name] = definition
        end
        return
      when Prism::SingletonClassNode
        return
      when Prism::CallNode
        if owner && (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode))
          return if node.name == :class_methods
          record_mixins(node, nesting) if %i[include prepend].include?(node.name)
        end
      end

      node.compact_child_nodes.each { |child| collect(child, path, nesting) }
    end

    def declare(name, kind, nesting)
      full = name.start_with?("::") ? name.delete_prefix("::") : [nesting.first, name].compact.join("::")
      @types[full] ||= Type.new(kind, {}, [], [])
      [full, *nesting]
    end

    def record_mixins(node, nesting)
      type = @types.fetch(nesting.first)
      list = (node.name == :prepend) ? type.prepends : type.includes
      # Each later call takes precedence, left to right within a call.
      names = Array(node.arguments&.arguments).filter_map { |arg| constant_name(arg) }
      list.unshift(*names.map { |name| [name, nesting] })
    end

    def factory_kind(node)
      return unless node.is_a?(Prism::CallNode)

      receiver = constant_name(node.receiver)&.delete_prefix("::")
      return :class if receiver == "Data" && node.name == :define
      return unless node.name == :new

      case receiver
      when "Struct", "Class" then :class
      when "Module" then :module
      end
    end

    def constant_name(node)
      node.full_name if node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
    rescue Prism::ConstantPathNode::DynamicPartsInConstantPathError
      nil
    end

    def resolve_mixins
      consumers = Hash.new { |h, k| h[k] = Set.new }
      @types.each do |owner, type|
        [type.includes, type.prepends].each do |list|
          list.map! { |name, nesting| resolve(name, nesting) }
          list.compact!
          list.each { |target| consumers[target] << owner }
        end
      end
      @mixin_consumers = consumers.sort.to_h.transform_values { |names| names.sort.freeze }.freeze
    end

    def resolve(name, nesting)
      paths = name.start_with?("::") ? [] : nesting.map { |scope| "#{scope}::#{name}" }
      target = (paths << name.delete_prefix("::")).find { |path| @types.key?(path) }
      target if @types[target]&.kind == :module
    end

    def expand(name, seen, order)
      return unless seen.add?(name)

      type = @types.fetch(name)
      type.prepends.each { |mod| expand(mod, seen, order) }
      order << name
      type.includes.each { |mod| expand(mod, seen, order) }
    end
  end
end

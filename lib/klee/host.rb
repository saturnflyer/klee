# frozen_string_literal: true

module Klee
  class Host
    Candidate = Data.define(:kind, :terms, :members, :calls, :dependencies)

    attr_reader :name, :mixins, :definitions, :calls

    def initialize(name, mixins, definitions)
      @name = name
      @mixins = mixins.freeze
      @definitions = definitions.freeze
      @calls = definitions.flat_map do |caller, definition|
        definition.calls.filter_map { |callee| [caller, callee].freeze if definitions.key?(callee) }
      end.sort.freeze
    end

    def callers_of(method_name)
      calls.filter_map { |from, to| from if to == method_name.to_s }
    end

    def cross_owner_calls
      calls.reject { |from, to| definitions.fetch(from).owner == definitions.fetch(to).owner }
    end

    def candidates(min_methods: 3)
      unless min_methods.is_a?(Integer) && min_methods >= 2
        raise ArgumentError, "min_methods must be an integer of at least 2"
      end

      parameter_groups(min_methods) + state_groups(min_methods)
    end

    private

    # A separate graph per pair prevents a method taking (a, b, c) from
    # joining an (a, b) group to an unrelated (b, c) group.
    def parameter_groups(min_methods)
      edges = Hash.new { |h, k| h[k] = [] }
      calls.each do |from, to|
        shared = definitions.fetch(from).parameters & definitions.fetch(to).parameters
        shared.sort.combination(2) { |pair| edges[pair] << [from, to] }
      end

      groups = edges.values.flat_map { |pairs| ConnectedComponents.from(pairs) }.uniq
      groups.filter_map do |names|
        next if names.size < min_methods

        common = names.map { |name| definitions.fetch(name).parameters }.reduce(:&)
        candidate(:parameters, common.sort, names)
      end.sort_by { |c| [-c.members.size, c.dependencies.size, c.terms, c.members.first.name] }
    end

    def state_groups(min_methods)
      tests = Hash.new { |h, k| h[k] = Set.new }
      writers = Hash.new { |h, k| h[k] = Set.new }
      definitions.each do |name, definition|
        definition.comparisons.each { |field| tests[field] << name }
        definition.writes.each { |field| writers[field] << name }
      end

      tests.filter_map do |field, names|
        next if names.size < min_methods || writers[field].empty?

        candidate(:state, [field], names | writers[field])
      end.sort_by { |c| [writers[c.terms.first].size, -c.members.size, c.terms] }
    end

    def candidate(kind, terms, names)
      members = definitions.values_at(*names.sort)
      outgoing = calls.select { |pair| names.include?(pair.first) }
      internal, external = outgoing.partition { |_, to| names.include?(to) }
      Candidate.new(kind, terms, members, internal, external.map(&:last).uniq.sort)
    end
  end
end

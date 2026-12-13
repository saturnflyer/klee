# frozen_string_literal: true

module Klee
  module ConnectedComponents
    def self.from(pairs)
      graph = Hash.new { |h, k| h[k] = Set.new }
      pairs.each do |a, b|
        graph[a] << b
        graph[b] << a
      end

      visited = Set.new
      clusters = []

      graph.each_key do |node|
        next if visited.include?(node)

        cluster = Set.new
        stack = [node]

        while stack.any?
          current = stack.pop
          next if visited.include?(current)

          visited << current
          cluster << current
          stack.concat(graph[current].to_a)
        end

        clusters << cluster if cluster.size > 1
      end

      clusters
    end
  end
end

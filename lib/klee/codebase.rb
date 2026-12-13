# frozen_string_literal: true

module Klee
  class Codebase
    def initialize(*patterns, ignore: [], threshold: 2)
      @patterns = patterns
      @ignore = ignore
      @threshold = threshold
    end

    def concepts
      @concepts ||= build_concept_index
    end

    def collaborators
      @collaborators ||= build_collaborator_index
    end

    def host(name)
      structure.host(name.to_s.delete_prefix("::"))
    end

    def mixin_consumers
      structure.mixin_consumers
    end

    def shared_fields(min_files: 3)
      @field_index ||= FieldIndex.new(sources)
      @field_index.groups(min_files: min_files)
    end

    private

    def structure
      @structure ||= StructureIndex.new(sources)
    end

    # Each structural index is opt-in. Stream one tree at a time so the
    # vocabulary scan pays no extra cost and no index retains source trees.
    def sources
      files.lazy.map do |path|
        result = Prism.parse_file(path)
        if (error = result.errors.first)
          raise Error, "#{path}:#{error.location.start_line}: #{error.message}"
        end

        [path, result.value]
      end
    end

    def files
      @patterns.flat_map { |p| Dir.glob(p) }
        .uniq
        .select { |f| File.file?(f) && f.end_with?(".rb") }
    end

    def analyzers
      @analyzers ||= files.map { |path| FileAnalyzer.new(path) }
    end

    def build_concept_index
      index = ConceptIndex.new(ignore: @ignore, threshold: @threshold)
      analyzers.each { |a| index.add(a) }
      index
    end

    def build_collaborator_index
      index = CollaboratorIndex.new(ignore: @ignore, threshold: @threshold)
      analyzers.each { |a| index.add(a) }
      index
    end
  end
end

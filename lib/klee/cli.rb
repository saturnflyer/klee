# frozen_string_literal: true

require "optparse"

module Klee
  class CLI
    def run(args)
      min_methods = 3
      parser = OptionParser.new do |opts|
        opts.banner = <<~HELP
          Usage: klee host CLASS [GLOB ...]        Show possible extractions
                 klee mixins [GLOB ...]            List direct mixin consumers
                 klee fields [GLOB ...]            Find repeated field lists

          Defaults to app/models/**/*.rb and lib/**/*.rb. Quote globs to let Klee expand them.
        HELP
        opts.on("--min-methods N", Integer, "Minimum connected methods or state tests (default 3)") { |n| min_methods = n }
        opts.on("-h", "--help", "Show this help") {
          puts opts
          return 0
        }
      end

      command, *paths = parser.parse(args)
      case command
      when "fields"
        groups = Klee.scan(*paths, profile: :rails).shared_fields
        puts "No shared field lists found." if groups.empty?
        groups.each do |group|
          puts "#{group.names.size} names — #{group.names.join(", ")}"
          group.locations.each { |loc| puts "  #{loc.name}  #{loc.path}:#{loc.line}" }
        end
      when "mixins"
        consumers = Klee.scan(*paths, profile: :rails).mixin_consumers
        puts "No local mixins found." if consumers.empty?
        consumers.sort_by { |mod, owners| [owners.size, mod] }.each do |mod, owners|
          puts "#{mod} (#{owners.size}) <- #{owners.join(", ")}"
        end
      when "host"
        name = paths.shift or raise ArgumentError, "Specify the class or module to inspect"
        host = Klee.scan(*paths, profile: :rails).host(name)
        report(host, host.candidates(min_methods: min_methods))
      else
        warn parser
        return 1
      end
      0
    rescue OptionParser::ParseError, ArgumentError, Error => e
      warn "klee: #{e.message}"
      1
    end

    private

    def report(host, groups)
      puts "#{host.name} — #{host.definitions.size} instance methods, #{host.mixins.size} local mixins"
      puts "#{host.cross_owner_calls.size} of #{host.calls.size} local call pairs cross owners"
      puts "No extraction candidates found." if groups.empty?
      groups.each do |group|
        puts
        puts "#{group.kind.capitalize} — #{group.terms.join(", ")}"
        group.members.each do |member|
          puts "  #{member.owner}##{member.name}#{role(group, member)}  #{member.path}:#{member.line}"
        end
        group.calls.group_by(&:first).each do |from, pairs|
          puts "    #{from} -> #{pairs.map(&:last).join(", ")}"
        end
        unless group.dependencies.empty?
          puts "  Other local calls (#{group.dependencies.size}) — #{group.dependencies.join(", ")}"
        end
      end
    end

    def role(group, member)
      return unless group.kind == :state

      field = group.terms.first
      roles = []
      roles << "tests" if member.comparisons.include?(field)
      roles << "writes" if member.writes.include?(field)
      " [#{roles.join(", ")}]"
    end
  end
end

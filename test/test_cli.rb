# frozen_string_literal: true

require "test_helper"
require "klee/cli"
require "tmpdir"

class TestCli < Minitest::Spec
  def project
    Dir.mktmpdir("klee-cli-") do |dir|
      Dir.chdir(dir) do
        Dir.mkdir("lib")
        File.write("lib/account.rb", <<~RUBY)
          class Account
            include Status
            def close = update!(status: :closed)
            def active? = status == :active
            def valid? = active? && status != :closed && allowed?
            def allowed? = true
            def fields = %i[name address phone]
          end
        RUBY
        File.write("lib/status.rb", <<~RUBY)
          module Status
            def closed? = status == :closed
            def entries = %w[name address phone]
          end
        RUBY
        File.write("lib/report.rb", "class Report\n  FIELDS = %i[name address phone]\nend\n")
        yield
      end
    end
  end

  def run_cli(*args, expected: 0)
    out, err = capture_io { assert_equal expected, Klee::CLI.new.run(args) }
    expected.zero? ? out : err
  end

  it "defaults to model and library files and shows source and dependencies" do
    project do
      assert_includes run_cli("mixins"), "Status (1) <- Account"
      assert_includes run_cli("fields"), "3 names — address, name, phone"
      output = run_cli("host", "Account")
      assert_includes output, "State — status"
      assert_includes output, "Account#close [writes]  lib/account.rb:3"
      assert_includes output, "Status#closed? [tests]  lib/status.rb:2"
      assert_includes output, "valid? -> active?"
      assert_includes output, "Other local calls (1) — allowed?"
      assert_includes run_cli("host", "Account", "--min-methods", "4"), "No extraction candidates"
      assert_includes run_cli("mixins", "lib/account.rb"), "No local mixins"
      assert_includes run_cli("fields", "lib/status.rb"), "No shared field lists"
    end
  end

  it "explains usage and reports bad inputs without a backtrace" do
    project do
      assert_includes run_cli("--help"), "klee host"
      assert_includes run_cli("host", expected: 1), "Specify the class"
      assert_includes run_cli("host", "Missing", expected: 1), "Missing"
      assert_includes run_cli("other", expected: 1), "Usage"
      assert_includes run_cli("--nonsense", expected: 1), "invalid option"
    end
  end
end

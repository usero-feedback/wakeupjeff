# usage: ruby formula-stub.rb <formula.rb> <source folder> <scratch Homebrew prefix> <version> install|test
# Runs a formula's own install or test steps without Homebrew. Covers only what our formula calls.
require "pathname"
require "fileutils"

FORMULA, SOURCE, BREW = ARGV.first(3).map { |path| File.realpath(path) }
KEG_VERSION, ACTION = ARGV.last(2)

class Pathname
  # Homebrew moves files out of the build folder; copying leaves the checkout alone.
  def install(*sources)
    mkpath
    sources.each { |s| FileUtils.cp_r(s, self) }
  end

  def install_symlink(*sources)
    mkpath
    sources.each { |s| FileUtils.ln_s(Pathname.new(s).relative_path_from(self), self/File.basename(s)) }
  end
end

class Formula
  include FileUtils

  class << self
    attr_reader :test_block

    [:desc, :homepage, :url, :sha256, :license, :bottle, :depends_on].each { |name| define_method(name) { |*| nil } }

    def test(&block)
      @test_block = block
    end
  end

  def name
    File.basename(FORMULA, ".rb")
  end

  def prefix
    Pathname.new(BREW)/"Cellar"/name/KEG_VERSION
  end

  def bin
    prefix/"bin"
  end

  def libexec
    prefix/"libexec"
  end

  def testpath
    Pathname.new(Dir.home)
  end

  def system(*args)
    Kernel.system(*args.map(&:to_s)) || raise("failed: #{args.join(" ")}")
  end

  def shell_output(command, want = 0)
    out = `#{command}`
    raise "#{command}: exit #{$?.exitstatus}, wanted #{want}\n#{out}" if $?.exitstatus != want

    out
  end

  def assert_match(text, out)
    raise "no #{text.inspect} in:\n#{out}" unless out.include?(text)
  end

  def assert_path_exists(path)
    raise "missing: #{path}" unless File.exist?(path)
  end
end

load FORMULA
formula = Object.const_get(File.basename(FORMULA, ".rb").capitalize).new
if ACTION == "test"
  formula.instance_eval(&formula.class.test_block)
else
  Dir.chdir(SOURCE) { formula.install }
  puts formula.caveats
end

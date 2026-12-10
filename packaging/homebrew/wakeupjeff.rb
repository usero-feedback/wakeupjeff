class Wakeupjeff < Formula
  desc "Keep a Mac awake with the lid closed, then put normal sleep back by itself"
  homepage "https://github.com/usero-feedback/wakeupjeff"
  # The release workflow swaps in both real checksums. For a new version, change it here and in root_url.
  url "https://github.com/usero-feedback/wakeupjeff/archive/refs/tags/v0.1.0.tar.gz"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"
  license "MIT"

  bottle do
    root_url "https://github.com/usero-feedback/wakeupjeff/releases/download/v0.1.0"
    sha256 cellar: :any_skip_relocation, all: "0000000000000000000000000000000000000000000000000000000000000000"
  end

  depends_on macos: :ventura

  def install
    libexec.install "bin", "lib.sh", "wakeupjeff-ctl.sh", "install-sudoers.sh"
    (libexec/"indicator").install "indicator/install.sh"
    system "indicator/build.sh", libexec/"indicator/wakeupjeff-indicator"
    bin.install_symlink libexec/"bin/wakeupjeff"
  end

  def caveats
    <<~EOS
      Finish the install (asks for your Mac password once):
        wakeupjeff setup

      Before you run brew uninstall, run:
        wakeupjeff uninstall
      If you skip it, the menu-bar icon and its timer stay behind.
    EOS
  end

  test do
    # Stand-ins, so the test never reads or changes the real sleep setting or launchd.
    (testpath/"pmset").write <<~SH
      #!/bin/bash
      echo " SleepDisabled 0"
    SH
    (testpath/"launchctl").write <<~SH
      #!/bin/bash
      exit 113
    SH
    chmod 0755, [testpath/"pmset", testpath/"launchctl"]
    ENV["WAKEUPJEFF_PMSET"] = (testpath/"pmset").to_s
    ENV["WAKEUPJEFF_LAUNCHCTL"] = (testpath/"launchctl").to_s
    ENV["WAKEUPJEFF_SUDOERS_FILE"] = (testpath/"no-rule").to_s

    output = shell_output("#{bin}/wakeupjeff status")
    assert_match "Normal sleep", output
    assert_match "Setup isn't finished. Run: wakeupjeff setup", output
    assert_match "usage: wakeupjeff", shell_output("#{bin}/wakeupjeff nonsense 2>&1", 2)
    assert_path_exists libexec/"indicator/wakeupjeff-indicator"
  end
end

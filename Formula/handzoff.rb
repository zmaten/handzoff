# Homebrew formula. This repository doubles as its tap:
#
#   brew tap zmaten/handzoff https://github.com/zmaten/handzoff
#   brew install --HEAD handzoff
#   handzoff demo     (a look at the app on a made-up board, no setup needed)
#   handzoff-setup
#
# It builds the app and puts `handzoff`, `hz` and `handzoff-setup` on the PATH.
# Homebrew may not write into a home directory, so `handzoff-setup` (install.sh
# with the app already built) does that part: config and the app in
# ~/Applications, which opens itself at login.
#
# There is no `url` yet: the first tag that carries this file gets one, with
# the `sha256` of its source archive, and `--HEAD` then drops out of the
# commands above.
class Handzoff < Formula
  desc "Hand Jira tickets to coding agents, watched from the macOS menu bar"
  homepage "https://github.com/zmaten/handzoff"
  license "MIT"
  head "https://github.com/zmaten/handzoff.git", branch: "master"

  depends_on macos: :ventura
  depends_on "jq"

  def install
    cd "app" do
      # SwiftPM's own sandbox cannot start inside Homebrew's
      inreplace "build-app.sh", "swift build -c release", "swift build --disable-sandbox -c release"
      with_env(HANDZOFF_VERSION: version.to_s) { system "./build-app.sh" }
      prefix.install "Handzoff.app"
    end
    libexec.install "engine", "install.sh"
    bin.install_symlink libexec/"engine/bin/handzoff"
    bin.install_symlink libexec/"engine/bin/handzoff" => "hz"
    # opt_* and HOMEBREW_PREFIX paths survive an upgrade; Cellar paths do not
    (bin/"handzoff-setup").write <<~SH
      #!/bin/zsh
      export HANDZOFF_APP_BUNDLE="#{opt_prefix}/Handzoff.app"
      export HANDZOFF_CLI_TARGET="#{HOMEBREW_PREFIX}/bin/handzoff"
      exec "#{opt_libexec}/install.sh" "$@"
    SH
  end

  def caveats
    <<~EOS
      A look at the app on a made-up board, before anything is set up:
        handzoff demo
      Finish the install, and run it again after every upgrade:
        handzoff-setup
      It creates ~/.config/handzoff, copies Handzoff.app into ~/Applications and
      offers to install OpenCode and jarkdown when they are missing.
    EOS
  end

  test do
    assert_match "Usage: handzoff", shell_output("#{bin}/handzoff help")
    assert_path_exists prefix/"Handzoff.app/Contents/MacOS/Handzoff"
  end
end

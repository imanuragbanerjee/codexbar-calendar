# DRAFT Homebrew Cask — move to `Casks/codexbar-calendar.rb` in your `homebrew-tap` repo
# once a tagged GitHub release archive is uploaded (public or via private tap).
#
# Convention:
#   Repo name:   github.com/imanuragbanerjee/homebrew-tap
#   File path:   Casks/codexbar-calendar.rb
#   Install cmd: brew install --cask imanuragbanerjee/tap/codexbar-calendar
#
# Generate archive + SHA256 locally with:
#   ./build.sh release

cask "codexbar-calendar" do
  version "0.1.0"
  sha256 "REPLACE_WITH_SHASUM_FROM_BUILD_SH_RELEASE"

  url "https://github.com/imanuragbanerjee/codexbar-calendar/releases/download/v#{version}/CodexBarCalendar-#{version}-arm64.zip"
  name "CodexBar Calendar"
  desc "Sync CodexBar quota windows and reset times into Apple Calendar"
  homepage "https://github.com/imanuragbanerjee/codexbar-calendar"

  depends_on macos: ">= :sonoma"
  depends_on arch: :arm64

  app "CodexBarCalendar.app"

  zap trash: [
    "~/Library/Application Support/CodexBarCalendar",
    "~/Library/Preferences/local.anurag.CodexBarCalendar.plist",
  ]
end

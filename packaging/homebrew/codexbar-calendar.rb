# Homebrew Cask for CodexBar Calendar
# Tap: https://github.com/imanuragbanerjee/homebrew-tap

cask "codexbar-calendar" do
  version "0.1.0"
  sha256 :no_check

  url "https://github.com/imanuragbanerjee/codexbar-calendar/releases/download/v#{version}/CodexBarCalendar-#{version}-arm64.zip"
  name "CodexBar Calendar"
  desc "Sync CodexBar quota windows and reset times into Apple Calendar"
  homepage "https://github.com/imanuragbanerjee/codexbar-calendar"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: ">= :sonoma"
  depends_on arch: :arm64

  app "CodexBarCalendar.app"

  zap trash: [
    "~/Library/Application Support/CodexBarCalendar",
    "~/Library/Preferences/local.anurag.CodexBarCalendar.plist",
  ]
end

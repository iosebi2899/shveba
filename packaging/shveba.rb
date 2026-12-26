# typed: strict
# frozen_string_literal: true

cask "shveba" do
  version "0.1.0"
  sha256 "25665aec9556545b9b4a5bb490ecb2981de7efe5778d9b393bdfb70a6d9e2bcb"

  url "https://github.com/iosebi2899/shveba/releases/download/v#{version}/Shveba-#{version}.dmg"
  name "Shveba"
  desc "Reminds you to rest your eyes and take a walk"
  homepage "https://github.com/iosebi2899/shveba"

  depends_on macos: ">= :golden_gate"

  app "Shveba.app"

  uninstall quit: "app.shveba.Shveba"

  zap trash: "~/Library/Preferences/app.shveba.Shveba.plist"

  caveats <<~EOS
    Shveba is not notarized by Apple. The first time you open it, click Done, then go to
    System Settings > Privacy & Security and click "Open Anyway".
  EOS
end

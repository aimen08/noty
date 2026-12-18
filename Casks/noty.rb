cask "noty" do
  arch intel: "-intel"

  # The release workflow rewrites the version and both checksums on every release.
  version "1.10.3"
  sha256 arm:   "acec46d2fb15914ec2a90651187597cb3158643a634e54e12c54074ef42b6984",
         intel: "f0deed57022b42ad8aca10226e6f5821b4760f3114077b60420ffe9ae7276311"

  url "https://github.com/aimen08/noty/releases/download/v#{version}/Noty#{arch}.dmg"
  name "Noty"
  desc "Sticky notes that live at the edge of the screen"
  homepage "https://github.com/aimen08/noty"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: :sequoia

  app "Noty.app"

  zap trash: [
    "~/Library/Application Support/Noty",
    "~/Library/Caches/app.noty.Noty",
    "~/Library/HTTPStorages/app.noty.Noty",
    "~/Library/Preferences/app.noty.Noty.plist",
  ]
end

require "test_helper"

class VersionTest < Minitest::Test
  def test_version_is_1_0_0
    # arrange
    # act
    version = Lucid::Case::VERSION

    # assert
    assert_equal "1.0.0", version
  end

  def test_changelog_has_a_1_0_0_section_mentioning_act_and_call_bang_removal
    # arrange
    path = File.expand_path("../../../CHANGELOG.md", __dir__)

    # act
    section = File.read(path)[/^## 1\.0\.0\b.*?(?=^## |\z)/m]

    # assert
    refute_nil section
    assert_match(/\bact\b/, section)
    assert_includes section, "call!"
  end

  def test_changelog_has_a_0_2_0_section_describing_events
    # arrange
    path = File.expand_path("../../../CHANGELOG.md", __dir__)

    # act
    section = File.read(path)[/^## 0\.2\.0\b.*?(?=^## |\z)/m]

    # assert
    refute_nil section
    assert_match(/event/i, section)
  end
end

require "test_helper"

class VersionTest < Minitest::Test
  def test_version_is_0_6_0
    # arrange
    # act
    version = Lucid::Case::VERSION

    # assert
    assert_equal "0.6.0", version
  end

  def test_changelog_has_a_0_6_0_section_describing_result_errors
    # arrange
    path = File.expand_path("../../../CHANGELOG.md", __dir__)

    # act
    section = File.read(path)[/^## 0\.6\.0\b.*?(?=^## |\z)/m]

    # assert
    refute_nil section
    assert_includes section, "Result::Error"
    assert_includes section, "result.errors"
  end

  def test_changelog_has_a_0_5_0_section_mentioning_act_and_call_bang
    # arrange
    path = File.expand_path("../../../CHANGELOG.md", __dir__)

    # act
    section = File.read(path)[/^## 0\.5\.0\b.*?(?=^## |\z)/m]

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

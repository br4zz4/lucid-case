require "test_helper"
require "open3"
require "rbconfig"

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

  def test_loading_the_gem_writes_nothing_to_stderr
    # arrange
    lib = File.expand_path("../../../lib", __dir__)

    # act
    _out, err, status = Open3.capture3(RbConfig.ruby, "-I#{lib}", "-e", 'require "lucid/case"')

    # assert
    assert status.success?
    assert_empty err
  end
end

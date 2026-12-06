# frozen_string_literal: true

require "test_helper"
require "open3"

module FEEL
  describe "without ActiveSupport" do
    it "should evaluate with no ActiveSupport loaded" do
      runner = File.expand_path("../../../test/without_active_support.rb", __dir__)
      out, status = Open3.capture2e(RbConfig.ruby, runner, "feel", File.expand_path("../without_active_support.rb", __dir__))
      _(out).must_equal "ok\n"
      _(status).must_be :success?
    end
  end
end

require "test_helper"

class Hls::ManifestBuilderTest < ActiveSupport::TestCase
  def segment_urls(manifest)
    manifest.lines.map(&:chomp).grep(%r{/(\d+)\.ts}).map { |l| l[%r{/(\d+)\.ts}, 1].to_i }
  end

  def extinfs(manifest)
    manifest.lines.map(&:chomp).grep(/#EXTINF:/).map { |l| l[/#EXTINF:([\d.]+)/, 1].to_f }
  end

  test "folds a degenerate sub-second trailing segment into the previous one" do
    # 198.06s would naively yield 100 segments with a 0.06s video-less tail.
    manifest = Hls::ManifestBuilder.estimated(198.06) { |i| "seg/#{i}.ts" }

    segs = segment_urls(manifest)
    assert_equal (0..98).to_a, segs, "degenerate final segment (99) must not be listed"
    assert_in_delta 2.06, extinfs(manifest).last, 0.001, "tail duration folded into the last segment"
  end

  test "keeps a substantial final segment" do
    # 199.0s → last segment is a full 1.0s, above the fold threshold.
    manifest = Hls::ManifestBuilder.estimated(199.0) { |i| "seg/#{i}.ts" }

    segs = segment_urls(manifest)
    assert_equal (0..99).to_a, segs
    assert_in_delta 1.0, extinfs(manifest).last, 0.001
  end

  test "exact multiple of segment duration is unchanged" do
    manifest = Hls::ManifestBuilder.estimated(100.0) { |i| "seg/#{i}.ts" }

    segs = segment_urls(manifest)
    assert_equal (0..49).to_a, segs
    assert_in_delta 2.0, extinfs(manifest).last, 0.001
  end

  test "single short video yields one segment" do
    manifest = Hls::ManifestBuilder.estimated(1.2) { |i| "seg/#{i}.ts" }

    assert_equal [0], segment_urls(manifest)
    assert_in_delta 1.2, extinfs(manifest).last, 0.001
    assert_includes manifest, "#EXT-X-ENDLIST"
  end
end

# Publishing mjml-rb 0.7.0

Release preparation bumps the version, validates the gem, and creates a draft
GitHub release targeting the release commit. Publishing the GitHub release and
pushing the gem to RubyGems are separate maintainer actions.

Before publishing, review the release commit and its CI results, inspect the
packaged gem, and smoke-test its API and CLI from outside the checkout. Confirm
that the draft targets the intended release commit and includes the matching
`mjml-rb-0.7.0.gem` asset. If the release commit changes, rebuild and replace the
asset and update the draft's target before publishing.

The prepared [release notes](releases/v0.7.0.md) and changelog use 2026-12-12.
Update the date if publication happens later.

Build the package from a clean checkout of the reviewed release commit.

```sh
set -e
test -z "$(git status --porcelain)"
test "$(ruby -Ilib -rmjml-rb/version -e 'print MjmlRb::VERSION')" = "0.7.0"
bundle exec rake test
gem build mjml-rb.gemspec
```

Run the following commands only after maintainer approval to publish.

```sh
gem push mjml-rb-0.7.0.gem
gh release edit v0.7.0 --repo faraquet/mjml-rb --draft=false --latest
```

Publishing the draft creates its `v0.7.0` tag at the selected target if the tag
does not already exist. `gem push` publishes to RubyGems using the maintainer's
credentials. `MjmlRb::MJML_COMPATIBILITY_VERSION` remains 5.4.1.

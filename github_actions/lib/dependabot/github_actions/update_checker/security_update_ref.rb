# typed: strong
# frozen_string_literal: true

require "dependabot/github_actions/update_checker"

module Dependabot
  module GithubActions
    class UpdateChecker < Dependabot::UpdateCheckers::Base
      extend T::Sig

      private

      sig do
        params(
          finder: LatestVersionFinder,
          source: T.nilable(GitSource),
          current_ref: T.nilable(String),
          source_checker: Dependabot::GitCommitChecker
        ).returns([T::Boolean, T.nilable(String)])
      end
      def security_update_ref(finder:, source:, current_ref:, source_checker:)
        lowest_fix = finder.lowest_security_fix_release
        return [false, nil] unless lowest_fix

        current_version = current_security_version(
          current_ref: current_ref,
          release_tag: lowest_fix.details.tag,
          source_checker: source_checker
        )
        if current_version && source
          return security_update_for_version(
            current_version,
            source,
            current_ref,
            lowest_fix.details.tag,
            source_checker
          )
        end
        if source && current_ref &&
           (version_comparator.date_tag?(current_ref) || source_checker.pinned_ref_looks_like_commit_sha?)
          date_ref = version_comparator.date_tag_for_current_ref(
            current_ref,
            lowest_fix.details.tag,
            source_checker
          )
          return security_update_for_date_ref(source, current_ref, date_ref, source_checker) if date_ref
        end

        [true, ref_for_release(lowest_fix.details, current_ref: current_ref, source_checker: source_checker)]
      end

      sig do
        params(
          current_ref: T.nilable(String),
          release_tag: String,
          source_checker: Dependabot::GitCommitChecker
        ).returns(T.nilable(Gem::Version))
      end
      def current_security_version(current_ref:, release_tag:, source_checker:)
        return unless current_ref

        version_comparator.version_for_current_ref(current_ref, release_tag, source_checker)
      end

      sig do
        params(
          current_version: Gem::Version,
          source: GitSource,
          current_ref: T.nilable(String),
          release_tag: String,
          source_checker: Dependabot::GitCommitChecker
        ).returns([T::Boolean, T.nilable(String)])
      end
      def security_update_for_version(current_version, source, current_ref, release_tag, source_checker)
        version = version_class.new(current_version.to_s)
        return [true, nil] unless security_advisories.any? { |advisory| advisory.vulnerable?(version) }

        source_ref = security_finder_ref(current_version, current_ref, release_tag, source_checker)
        finder_source = security_finder_source(source, current_ref, source_ref)
        finder_ref = version_class.correct?(source_ref) ? source_ref : current_version.to_s
        source_finder = latest_version_finder_for(
          finder_source,
          ref: finder_ref,
          minimum_version: version_class.new(current_version.to_s)
        )
        new_tag = source_finder.lowest_security_fix_release
        return [true, nil] unless new_tag

        [
          true,
          ref_for_release(new_tag.details, current_ref: current_ref, source_checker: source_checker)
        ]
      end

      sig do
        params(
          current_version: Gem::Version,
          current_ref: T.nilable(String),
          release_tag: String,
          source_checker: Dependabot::GitCommitChecker
        ).returns(String)
      end
      def security_finder_ref(current_version, current_ref, release_tag, source_checker)
        return current_ref if current_ref && !source_checker.pinned_ref_looks_like_commit_sha?

        if current_ref && source_checker.pinned_ref_looks_like_commit_sha?
          version_comparator.version_tag_for_current_ref(current_ref, release_tag, current_version) ||
            current_version.to_s
        else
          current_version.to_s
        end
      end

      sig do
        params(source: GitSource, current_ref: T.nilable(String), source_ref: String)
          .returns(GitSource)
      end
      def security_finder_source(source, current_ref, source_ref)
        return source if source_ref == current_ref

        source.merge(ref: source_ref)
      end

      sig do
        params(
          source: GitSource,
          current_ref: T.nilable(String),
          date_ref: T.nilable(String),
          source_checker: Dependabot::GitCommitChecker
        ).returns([T::Boolean, T.nilable(String)])
      end
      def security_update_for_date_ref(source, current_ref, date_ref, source_checker)
        return [true, nil] unless date_ref

        date_version = date_ref.match(Dependabot::GitCommitChecker::VERSION_REGEX)&.[](:version)
        return [true, nil] unless date_version
        return [true, nil] unless security_advisories.any? do |advisory|
          advisory.vulnerable?(version_class.new(date_version))
        end

        finder_source = if source_checker.pinned_ref_looks_like_commit_sha?
                          source.merge(ref: date_ref)
                        else
                          source
                        end
        source_finder = latest_version_finder_for(finder_source, ref: date_version)
        source_fix = source_finder.lowest_security_fix_release
        return [true, nil] unless source_fix

        [
          true,
          ref_for_release(source_fix.details, current_ref: current_ref, source_checker: source_checker)
        ]
      end
    end
  end
end

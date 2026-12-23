# typed: strict
# frozen_string_literal: true

require "yaml"
require "did_you_mean"

require "ruby_indexer/lib/ruby_indexer/uri"
require "ruby_indexer/lib/ruby_indexer/visibility_scope"
require "ruby_indexer/lib/ruby_indexer/declaration_listener"
require "ruby_indexer/lib/ruby_indexer/reference_finder"
require "ruby_indexer/lib/ruby_indexer/enhancement"
require "ruby_indexer/lib/ruby_indexer/index"
require "ruby_indexer/lib/ruby_indexer/entry"
require "ruby_indexer/lib/ruby_indexer/configuration"
require "ruby_indexer/lib/ruby_indexer/prefix_tree"
require "ruby_indexer/lib/ruby_indexer/location"
require "ruby_indexer/lib/ruby_indexer/rbs_indexer"

module RubyIndexer
  # Prism 2 replaced `MissingNode` with `ErrorRecoveryNode` and renamed the related constant path error. The constants
  # are resolved dynamically because only one of each pair exists, depending on the version of Prism
  # rubocop:disable Sorbet/ConstantsFromStrings
  ERROR_RECOVERY_NODE = (
    Prism.const_defined?(:ErrorRecoveryNode) ? Prism.const_get(:ErrorRecoveryNode) : Prism.const_get(:MissingNode)
  ) #: Class[Prism::Node]
  ERROR_RECOVERY_IN_CONSTANT_PATH_ERROR = (
    if Prism::ConstantPathNode.const_defined?(:ErrorRecoveryNodesInConstantPathError)
      Prism::ConstantPathNode.const_get(:ErrorRecoveryNodesInConstantPathError)
    else
      Prism::ConstantPathNode.const_get(:MissingNodesInConstantPathError)
    end
  ) #: Class[StandardError]
  # rubocop:enable Sorbet/ConstantsFromStrings

  class << self
    # Prism 1.x counted characters for UTF-8 code units, whereas Prism 2 counts bytes. Positions in the language server
    # are translated to characters for UTF-8, so we ask for UTF-32 code units (characters) to get the same result with
    # both versions of Prism
    #: (Encoding encoding) -> Encoding
    def code_units_encoding(encoding)
      encoding == Encoding::UTF_8 ? Encoding::UTF_32LE : encoding
    end
  end
end

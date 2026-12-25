# typed: true
# frozen_string_literal: true

require "test_helper"

module RubyLsp
  class TypeInferrerTest < Minitest::Test
    def setup
      @graph = Rubydex::Graph.new
      @type_inferrer = TypeInferrer.new(@graph)
    end

    def test_infer_receiver_type_self_inside_method
      node_context = index_and_locate(<<~RUBY, { line: 2, character: 4 })
        class Foo
          def bar
            baz
          end
        end
      RUBY

      assert_equal("Foo", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_self_inside_class_body
      node_context = index_and_locate(<<~RUBY, { line: 1, character: 2 })
        class Foo
          baz
        end
      RUBY

      assert_equal("Foo::<Foo>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_self_inside_singleton_method
      node_context = index_and_locate(<<~RUBY, { line: 2, character: 4 })
        class Foo
          def self.bar
            baz
          end
        end
      RUBY

      assert_equal("Foo::<Foo>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_self_inside_method_with_constant_receiver
      node_context = index_and_locate(<<~RUBY, { line: 4, character: 4 })
        class Bar; end

        class Foo
          def Bar.baz
            @var
          end
        end
      RUBY

      assert_equal("Bar::<Bar>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_instance_variables_in_method_with_constant_receiver
      node_context = index_and_locate(<<~RUBY, { line: 4, character: 4 })
        class Bar; end

        class Foo
          def Bar.baz
            @hello1
          end
        end
      RUBY

      assert_equal("Bar::<Bar>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_self_inside_method_with_dynamic_receiver
      node_context = index_and_locate(<<~RUBY, { line: 5, character: 4 })
        class Bar; end
        var = Bar

        class Foo
          def var.baz
            @var
          end
        end
      RUBY

      assert_nil(@type_inferrer.infer_receiver_type(node_context))
    end

    def test_infer_receiver_inside_hoisted_parent_scope
      node_context = index_and_locate(<<~RUBY, { line: 4, character: 4 })
        module Bar; end

        module Foo
          class Bar::Baz
            @var
          end
        end
      RUBY

      assert_equal("Bar::Baz::<Baz>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_inside_inherited_parent_scope
      node_context = index_and_locate(<<~RUBY, { line: 8, character: 4 })
        module Bar
          module Baz; end
        end

        module Foo
          include Bar

          class Baz::Qux
            @var
          end
        end
      RUBY

      assert_equal("Bar::Baz::Qux::<Qux>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_class_variables_in_method_with_constant_receiver
      node_context = index_and_locate(<<~RUBY, { line: 4, character: 4 })
        class Bar; end

        class Foo
          def Bar.baz
            @@hello1
          end
        end
      RUBY

      # Class variables follow lexical scope, not the method receiver
      assert_equal("Foo", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_self_inside_singleton_block_body
      node_context = index_and_locate(<<~RUBY, { line: 2, character: 4 })
        class Foo
          class << self
            baz
          end
        end
      RUBY

      assert_equal("Foo::<Foo>::<<Foo>>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_self_inside_singleton_block_method
      node_context = index_and_locate(<<~RUBY, { line: 3, character: 6 })
        class Foo
          class << self
            def bar
              baz
            end
          end
        end
      RUBY

      assert_equal("Foo::<Foo>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_constant
      node_context = index_and_locate(<<~RUBY, { line: 4, character: 4 })
        class Foo
          def bar; end
        end

        Foo.bar
      RUBY

      assert_equal("Foo::<Foo>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_constant_path
      node_context = index_and_locate(<<~RUBY, { line: 6, character: 9 })
        module Foo
          class Bar
            def baz; end
          end
        end

        Foo::Bar.baz
      RUBY

      assert_equal("Foo::Bar::<Bar>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_constant_alias
      node_context = index_and_locate(<<~RUBY, { line: 7, character: 6 })
        module Foo
          def self.bar; end
        end

        class Baz
          Qux = ::Foo

          Qux.bar
        end
      RUBY

      assert_equal("Foo::<Foo>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_chained_constant_alias
      node_context = index_and_locate(<<~RUBY, { line: 7, character: 7 })
        module Foo
          class Bar; end
        end

        First = Foo::Bar
        Second = First

        Second.baz
      RUBY

      assert_equal("Foo::Bar::<Bar>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_circular_constant_alias
      node_context = index_and_locate(<<~RUBY, { line: 3, character: 6 })
        First = Second
        Second = First

        First.foo
      RUBY

      # There's no real type to find here. We only need to make sure that we don't loop forever
      assert_match(/\A(First|Second)::/, @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_unresolved_constant_alias
      node_context = index_and_locate(<<~RUBY, { line: 2, character: 4 })
        Foo = DoesNotExist

        Foo.bar
      RUBY

      assert_equal("Foo::<Foo>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_object_instantiation_receiver_through_constant_alias
      node_context = index_and_locate(<<~RUBY, { line: 3, character: 8 })
        class Foo; end
        Bar = Foo

        Bar.new.baz
      RUBY

      assert_equal("Foo", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_top_level_receiver
      node_context = index_and_locate(<<~RUBY, { line: 0, character: 0 })
        foo
      RUBY

      assert_equal("Object", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_instance_variables_in_class_body
      node_context = index_and_locate(<<~RUBY, { line: 1, character: 2 })
        class Foo
          @hello1
        end
      RUBY

      assert_equal("Foo::<Foo>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_instance_variables_in_singleton_method
      node_context = index_and_locate(<<~RUBY, { line: 2, character: 4 })
        class Foo
          def self.bar
            @hello1
          end
        end
      RUBY

      assert_equal("Foo::<Foo>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_instance_variables_in_singleton_block_body
      node_context = index_and_locate(<<~RUBY, { line: 2, character: 4 })
        class Foo
          class << self
            @hello1
          end
        end
      RUBY

      assert_equal("Foo::<Foo>::<<Foo>>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_in_namespaced_singleton_method
      node_context = index_and_locate(<<~RUBY, { line: 2, character: 4 })
        class Foo::Bar
          def self.foo
            bar
          end
        end
      RUBY

      result = @type_inferrer.infer_receiver_type(node_context).name
      assert_equal("Foo::Bar::<Bar>", result)
    end

    def test_infer_receiver_type_instance_variables_in_singleton_block_method
      node_context = index_and_locate(<<~RUBY, { line: 3, character: 6 })
        class Foo
          class << self
            def bar
              @hello1
            end
          end
        end
      RUBY

      assert_equal("Foo::<Foo>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_instance_variables_in_instance_method
      node_context = index_and_locate(<<~RUBY, { line: 2, character: 4 })
        class Foo
          def bar
            @hello1
          end
        end
      RUBY

      assert_equal("Foo", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_top_level_instance_variables
      node_context = index_and_locate(<<~RUBY, { line: 0, character: 0 })
        @foo
      RUBY

      assert_equal("Object", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_guessed_types_for_local_variable_receiver
      node_context = index_and_locate(<<~RUBY, { line: 4, character: 5 })
        class User
        end

        user = something
        user.name
      RUBY

      assert_equal("User", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_guessed_types_for_chained_method_calls
      node_context = index_and_locate(<<~RUBY, { line: 3, character: 15 })
        class User
        end

        something.user.name
      RUBY

      assert_equal("User", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_guessed_types_for_instance_variable_receiver
      node_context = index_and_locate(<<~RUBY, { line: 4, character: 6 })
        class User
        end

        @user = something
        @user.name
      RUBY

      assert_equal("User", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_guessed_types_for_method_call_receiver
      node_context = index_and_locate(<<~RUBY, { line: 3, character: 5 })
        class User
        end

        user.name
      RUBY

      assert_equal("User", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_guessed_types_returns_nil_when_resolved_constant_is_not_a_namespace
      node_context = index_and_locate(<<~RUBY, { line: 2, character: 4 })
        User = "guest"

        user.name
      RUBY

      assert_nil(@type_inferrer.infer_receiver_type(node_context))
    end

    def test_infer_guessed_types_returns_nil_when_search_fallback_finds_non_namespace
      node_context = index_and_locate(<<~RUBY, { line: 4, character: 9 })
        module Foo
          SOMETHING = 1
        end

        something.bar
      RUBY

      assert_nil(@type_inferrer.infer_receiver_type(node_context))
    end

    def test_infer_guessed_types_inside_nesting
      node_context = index_and_locate(<<~RUBY, { line: 9, character: 9 })
        module Blog
          class User
          end
        end

        module Admin
          class User
          end

          user.name
        end
      RUBY

      assert_equal("Admin::User", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_forwarding_super_receiver
      node_context = index_and_locate(<<~RUBY, { line: 2, character: 4 })
        class Foo < Bar
          def initialize
            super
          end
        end
      RUBY

      assert_equal("Foo", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_super_receiver
      node_context = index_and_locate(<<~RUBY, { line: 2, character: 4 })
        class Foo < Bar
          def initialize(a, b, c)
            super()
          end
        end
      RUBY

      assert_equal("Foo", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_string_literal
      node_context = index_and_locate(<<~RUBY, { line: 0, character: 3 })
        "".upcase
      RUBY

      assert_equal("String", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_symbol_literal
      node_context = index_and_locate(<<~RUBY, { line: 0, character: 5 })
        :foo.to_s
      RUBY

      assert_equal("Symbol", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_array_literal
      node_context = index_and_locate(<<~RUBY, { line: 0, character: 3 })
        [].first
      RUBY

      assert_equal("Array", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_hash_literal
      node_context = index_and_locate(<<~RUBY, { line: 0, character: 3 })
        {}.keys
      RUBY

      assert_equal("Hash", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_integer_literal
      node_context = index_and_locate(<<~RUBY, { line: 0, character: 3 })
        10.to_s
      RUBY

      assert_equal("Integer", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_float_literal
      node_context = index_and_locate(<<~RUBY, { line: 0, character: 4 })
        1.5.to_s
      RUBY

      assert_equal("Float", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_regexp_literal
      node_context = index_and_locate(<<~RUBY, { line: 0, character: 5 })
        /abc/.match("abc")
      RUBY

      assert_equal("Regexp", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_nil_literal
      node_context = index_and_locate(<<~RUBY, { line: 0, character: 4 })
        nil.to_s
      RUBY

      assert_equal("NilClass", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_true_literal
      node_context = index_and_locate(<<~RUBY, { line: 0, character: 5 })
        true.to_s
      RUBY

      assert_equal("TrueClass", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_false_literal
      node_context = index_and_locate(<<~RUBY, { line: 0, character: 6 })
        false.to_s
      RUBY

      assert_equal("FalseClass", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_range_literal
      node_context = index_and_locate(<<~RUBY, { line: 0, character: 8 })
        (5..10).to_a
      RUBY

      assert_equal("Range", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_lambda_literal
      node_context = index_and_locate(<<~RUBY, { line: 0, character: 5 })
        ->{}.call
      RUBY

      assert_equal("Proc", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_self_type_for_compact_namespace
      node_context = index_and_locate(<<~RUBY, { line: 1, character: 3 })
        class Admin::User
          validates
        end
      RUBY

      assert_equal("Admin::User::<User>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_self_type_for_compact_namespace_inside_method
      node_context = index_and_locate(<<~RUBY, { line: 2, character: 4 })
        class Admin::User
          def foo
            hello
          end
        end
      RUBY

      assert_equal("Admin::User", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_self_type_for_compact_namespace_inside_singleton_method
      node_context = index_and_locate(<<~RUBY, { line: 2, character: 4 })
        class Admin::User
          def self.foo
            hello
          end
        end
      RUBY

      assert_equal("Admin::User::<User>", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_class_variables_in_class_body
      node_context = index_and_locate(<<~RUBY, { line: 1, character: 2 })
        class Foo
          @@hello1
        end
      RUBY

      assert_equal("Foo", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_class_variables_in_singleton_method
      node_context = index_and_locate(<<~RUBY, { line: 2, character: 4 })
        class Foo
          def self.bar
            @@hello1
          end
        end
      RUBY

      assert_equal("Foo", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_class_variables_in_singleton_block_body
      node_context = index_and_locate(<<~RUBY, { line: 2, character: 4 })
        class Foo
          class << self
            @@hello1
          end
        end
      RUBY

      assert_equal("Foo", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_class_variables_in_singleton_block_method
      node_context = index_and_locate(<<~RUBY, { line: 3, character: 6 })
        class Foo
          class << self
            def bar
              @@hello1
            end
          end
        end
      RUBY

      assert_equal("Foo", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_receiver_type_class_variables_in_instance_method
      node_context = index_and_locate(<<~RUBY, { line: 2, character: 4 })
        class Foo
          def bar
            @@hello1
          end
        end
      RUBY

      assert_equal("Foo", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_top_level_class_variables
      node_context = index_and_locate(<<~RUBY, { line: 0, character: 0 })
        @@foo
      RUBY

      assert_equal("Object", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_object_instantiation_receiver
      node_context = index_and_locate(<<~RUBY, { line: 1, character: 8 })
        class Foo; end
        Foo.new.bar
      RUBY

      assert_equal("Foo", @type_inferrer.infer_receiver_type(node_context).name)
    end

    def test_infer_object_instantiation_receiver_is_ignored_if_new_is_overridden
      node_context = index_and_locate(<<~RUBY, { line: 8, character: 8 })
        module Bar
          def new; end
        end

        class Foo
          extend Bar
        end

        Foo.new.bar
      RUBY

      assert_nil(@type_inferrer.infer_receiver_type(node_context))
    end

    private

    def index_and_locate(source, position)
      @graph.index_source(URI::Generic.from_path(path: "/fake/path/foo.rb").to_s, source, "ruby")
      @graph.resolve

      document = RubyLsp::RubyDocument.new(
        source: source,
        version: 1,
        uri: URI::Generic.build(scheme: "file", path: "/fake/path/foo.rb"),
        global_state: RubyLsp::GlobalState.new,
      )
      document.locate_node(position)
    end
  end
end

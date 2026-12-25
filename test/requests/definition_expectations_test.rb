# typed: true
# frozen_string_literal: true

require "test_helper"
require_relative "support/expectations_test_runner"

class DefinitionExpectationsTest < ExpectationsTestRunner
  expectations_tests RubyLsp::Requests::Definition, "definition"

  # Skip add-on loading by default — only test_definition_addons needs it
  def with_server(source = nil, uri = Kernel.URI("file:///fake.rb"), stub_no_typechecker: false, load_addons: false,
    &block)
    super
  end

  def run_expectations(source)
    # We need to pretend that Sorbet is not a dependency or else we can't properly test
    with_server(source, stub_no_typechecker: true) do |server, uri|
      position = @__params&.first || { character: 0, line: 0 }

      graph = server.global_state.graph
      graph.index_all([File.expand_path("../../lib/ruby_lsp/server.rb", __dir__)])
      graph.resolve

      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: position },
      )
      response = server.pop_response.response

      case response
      when RubyLsp::Interface::Location
        attributes = response.attributes
        fake_path = attributes[:uri].split("/").last(2).join("/")
        response.instance_variable_set(:@attributes, attributes.merge("uri" => "file:///#{fake_path}"))
      when Array
        response.each do |location|
          attributes = location.attributes #: untyped

          case location
          when RubyLsp::Interface::LocationLink
            fake_path = attributes[:targetUri].split("/").last(2).join("/") #: String
            location.instance_variable_set(:@attributes, attributes.merge("targetUri" => "file:///#{fake_path}"))
          else
            fake_path = attributes[:uri].split("/").last(2).join("/") #: String
            location.instance_variable_set(:@attributes, attributes.merge("uri" => "file:///#{fake_path}"))
          end
        end
      end

      response
    end
  end

  def test_jumping_to_rbs
    with_server("Pathname") do |server, uri|
      graph = server.global_state.graph
      graph.index_all([gem_path("rbs").join("core").join("pathname.rbs").to_s])
      graph.resolve

      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 0, line: 0 } },
      )
      refute_empty(server.pop_response.response)
    end
  end

  def test_constant_precision
    source = <<~RUBY
      module Foo
        module Bar
          class Baz
          end
        end
      end

      Foo::Bar::Baz
    RUBY

    with_server(source, stub_no_typechecker: true) do |server, uri|
      # Foo
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { line: 7, character: 0 } },
      )
      range = server.pop_response.response[0].attributes[:targetRange].attributes
      range_hash = { start: range[:start].to_hash, end: range[:end].to_hash }
      assert_equal({ start: { line: 0, character: 0 }, end: { line: 5, character: 3 } }, range_hash)

      # Foo::Bar
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { line: 7, character: 5 } },
      )
      range = server.pop_response.response[0].attributes[:targetRange].attributes
      range_hash = { start: range[:start].to_hash, end: range[:end].to_hash }
      assert_equal({ start: { line: 1, character: 2 }, end: { line: 4, character: 5 } }, range_hash)

      # Foo::Bar::Baz
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { line: 7, character: 10 } },
      )
      range = server.pop_response.response[0].attributes[:targetRange].attributes
      range_hash = { start: range[:start].to_hash, end: range[:end].to_hash }
      assert_equal({ start: { line: 2, character: 4 }, end: { line: 3, character: 7 } }, range_hash)
    end
  end

  def test_multibyte_character_precision
    source = <<~RUBY
      module Fほげ
        module Bar
          class Baz
          end
        end
      end

      Fほげ::Bar::Baz
    RUBY

    with_server(source, stub_no_typechecker: true) do |server, uri|
      # Foo
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { line: 7, character: 0 } },
      )
      range = server.pop_response.response[0].attributes[:targetRange].attributes
      range_hash = { start: range[:start].to_hash, end: range[:end].to_hash }
      assert_equal({ start: { line: 0, character: 0 }, end: { line: 5, character: 3 } }, range_hash)
    end
  end

  def test_jumping_to_a_gem_default_require
    with_server("require \"minitest\"") do |server, uri|
      graph = server.global_state.graph
      minitest_paths = Dir.glob("#{gem_path("minitest")}/**/*.rb")
      minitest_path = gem_path("minitest").join("lib").join("minitest.rb").to_s
      minitest_paths << minitest_path
      graph.index_all(minitest_paths)
      graph.resolve

      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 10, line: 0 } },
      )
      assert_equal(URI::Generic.from_path(path: minitest_path).to_s, server.pop_response.response.first.attributes[:uri])
    end
  end

  def test_jumping_to_private_constant_inside_the_same_namespace
    source = <<~RUBY
      class A
        CONST = 123
        private_constant(:CONST)

        CONST
      end
    RUBY

    with_server(source, stub_no_typechecker: true) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 2, line: 4 } },
      )
      response = server.pop_response

      assert_instance_of(RubyLsp::Result, response)
      assert_equal(uri.to_s, response.response.first.attributes[:targetUri])
    end
  end

  def test_jumping_to_private_constant_from_different_namespace
    source = <<~RUBY
      class A
        CONST = 123
        private_constant(:CONST)
      end

      A::CONST # invalid private reference
    RUBY

    with_server(source, stub_no_typechecker: true) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 3, line: 5 } },
      )
      assert_empty(server.pop_response.response)
    end
  end

  def test_jumping_to_private_method_with_implicit_self
    source = <<~RUBY
      class A
        def bar
          foo
        end

        private

        def foo; end
      end
    RUBY

    with_server(source, stub_no_typechecker: true) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 2 } },
      )
      response = server.pop_response.response
      refute_empty(response)
      assert_equal(uri.to_s, response.first.attributes[:targetUri])
    end
  end

  def test_does_not_jump_to_private_method_called_with_explicit_external_receiver
    source = <<~RUBY
      class A
        private

        def foo; end
      end

      class B
        def bar
          a = A.new
          a.foo
        end
      end
    RUBY

    with_server(source, stub_no_typechecker: true) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 6, line: 9 } },
      )
      assert_empty(server.pop_response.response)
    end
  end

  def test_jumps_to_protected_method_inside_same_class
    source = <<~RUBY
      class A
        def bar
          self.foo
        end

        protected

        def foo; end
      end
    RUBY

    with_server(source, stub_no_typechecker: true) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 9, line: 2 } },
      )
      response = server.pop_response.response
      refute_empty(response)
      assert_equal(uri.to_s, response.first.attributes[:targetUri])
    end
  end

  def test_jumps_to_protected_method_called_from_subclass
    source = <<~RUBY
      class A
        protected

        def foo; end
      end

      class B < A
        def bar
          a = A.new
          a.foo
        end
      end
    RUBY

    with_server(source, stub_no_typechecker: true) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 6, line: 9 } },
      )
      response = server.pop_response.response
      refute_empty(response)
      assert_equal(uri.to_s, response.first.attributes[:targetUri])
    end
  end

  def test_does_not_jump_to_protected_method_from_unrelated_class
    source = <<~RUBY
      class A
        protected

        def foo; end
      end

      class C
        def bar
          a = A.new
          a.foo
        end
      end
    RUBY

    with_server(source, stub_no_typechecker: true) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 6, line: 9 } },
      )
      assert_empty(server.pop_response.response)
    end
  end

  def test_definition_addons
    source = <<~RUBY
      class Target
      end

      Target
    RUBY

    begin
      create_definition_addon

      with_server(source, stub_no_typechecker: true, load_addons: true) do |server, uri|
        server.process_message(
          id: 1,
          method: "textDocument/definition",
          params: { textDocument: { uri: uri }, position: { character: 0, line: 3 } },
        )
        response = server.pop_response.response

        assert_equal(2, response.size)
        assert_match("fake.rb", response[0].target_uri)
        assert_match("generated_by_addon.rb", response[1].uri)
      end
    ensure
      RubyLsp::Addon.addon_classes.clear
    end
  end

  def test_jumping_to_method_definitions_when_declaration_exists
    source = <<~RUBY
      # typed: false

      class A
        def bar
          foo
        end

        def foo; end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 4 } },
      )
      assert_equal(uri.to_s, server.pop_response.response.first.attributes[:targetUri])
    end
  end

  def test_can_jump_to_method_with_two_definitions
    first_source = <<~RUBY
      # typed: false

      class A
        def bar
          foo
        end

        def foo; end
      end
    RUBY

    with_server(first_source) do |server, uri|
      second_uri = URI("file:///folder/fake2.rb")
      second_source = <<~RUBY
        # typed: false

        class A
          def foo; end
        end
      RUBY
      server.process_message({
        method: "textDocument/didOpen",
        params: {
          textDocument: {
            uri: second_uri,
            text: second_source,
            version: 1,
            languageId: "ruby",
          },
        },
      })
      graph = server.global_state.graph
      graph.index_source(second_uri.to_s, second_source, "ruby")
      graph.resolve

      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 4 } },
      )

      first_definition, second_definition = server.pop_response.response
      assert_equal(uri.to_s, first_definition.attributes[:targetUri])
      assert_equal(second_uri.to_s, second_definition.attributes[:targetUri])
    end
  end

  def test_jumping_to_method_method_calls_on_explicit_self
    source = <<~RUBY
      # typed: false

      class A
        def bar
          self.foo
        end

        def foo; end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 9, line: 4 } },
      )
      assert_equal(uri.to_s, server.pop_response.response.first.attributes[:targetUri])
    end
  end

  def test_does_nothing_when_declaration_does_not_exist
    source = <<~RUBY
      # typed: false

      class A
        def bar
          foo
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 4 } },
      )
      assert_empty(server.pop_response.response)
    end
  end

  def test_jumping_to_autoload_definition_when_declaration_exists
    source = <<~RUBY
      # typed: ignore

      class Foo
        autoload :Bar, "bar"
      end
    RUBY

    with_server(source) do |server, uri|
      graph = server.global_state.graph
      graph.index_source(URI::Generic.from_path(path: "/fake/path/bar.rb").to_s, <<~RUBY, "ruby")
        class Foo::Bar; end
      RUBY
      graph.index_source(URI::Generic.from_path(path: "/fake/path/baz.rb").to_s, <<~RUBY, "ruby")
        class Foo::Bar; end
      RUBY
      graph.resolve

      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 12, line: 3 } },
      )

      response = server.pop_response.response
      # This feature simply does a constant lookup on the symbol passed to autoload, instead of jumping into the
      # autoloaded path
      # This is because there's no guarantee that the autoloaded file actually defines the constant. But if it does,
      # then it will be listed in the result anyway
      assert_equal(2, response.size)
      assert_equal("file:///fake/path/bar.rb", response.first.attributes[:targetUri])
      assert_equal("file:///fake/path/baz.rb", response.last.attributes[:targetUri])
    end
  end

  def test_go_to_definition_for_send_symbol
    source = <<~RUBY
      class Foo
        def foo; end
      end

      obj = Foo.new
      obj.send(:foo)
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 11, line: 5 } },
      )
      response = server.pop_response.response.first
      assert_equal(1, response.target_range.start.line)
      assert_equal(1, response.target_range.end.line)
    end
  end

  def test_go_to_definition_for_send_symbol_multiple_objects
    source = <<~RUBY
      class Foo
        def foo; end
      end

      class Bar
        def foo; end
      end

      f = Foo.new
      b = Bar.new

      f.send(:foo)
      b.send(:foo)
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 9, line: 11 } },
      )
      response = server.pop_response.response
      assert_equal(2, response.size)
      response.sort_by! { |location| location.target_range.start.line }

      assert_equal(1, response[0].target_range.start.line)
      assert_equal(1, response[0].target_range.end.line)

      assert_equal(5, response[1].target_range.start.line)
      assert_equal(5, response[1].target_range.end.line)
    end
  end

  def test_go_to_definition_ignores_non_method_send_symbol
    source = <<~RUBY
      class Foo
        def foo; end
      end

      obj = Foo.new
      obj.send(:foo, :foo)
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 17, line: 5 } },
      )
      response = server.pop_response.response

      assert_empty(response)
    end
  end

  def test_go_to_definition_for_send_string
    source = <<~RUBY
      class Foo
        def foo; end
      end

      obj = Foo.new
      obj.send("foo")
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 2,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 11, line: 5 } },
      )
      response = server.pop_response.response.first
      assert_equal(1, response.target_range.start.line)
      assert_equal(1, response.target_range.end.line)
    end
  end

  def test_go_to_definition_for_send_string_multiple_objects
    source = <<~RUBY
      class Foo
        def foo; end
      end

      class Bar
        def foo; end
      end

      f = Foo.new
      b = Bar.new

      f.send("foo")
      b.send("foo")
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 9, line: 11 } },
      )
      response = server.pop_response.response
      assert_equal(2, response.size)
      response.sort_by! { |location| location.target_range.start.line }

      assert_equal(1, response[0].target_range.start.line)
      assert_equal(1, response[0].target_range.end.line)

      assert_equal(5, response[1].target_range.start.line)
      assert_equal(5, response[1].target_range.end.line)
    end
  end

  def test_go_to_definition_ignores_non_method_string_symbol
    source = <<~RUBY
      class Foo
        def foo; end
      end

      obj = Foo.new
      obj.send("foo", "foo")
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 17, line: 5 } },
      )
      response = server.pop_response.response

      assert_empty(response)
    end
  end

  def test_does_nothing_when_autoload_declaration_does_not_exist
    source = <<~RUBY
      # typed: ignore

      class Foo
        autoload :Bar, "bar"
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 3, line: 3 } },
      )
      assert_empty(server.pop_response.response)
    end
  end

  def test_members_of_dynamic_namespaces_are_not_found
    source = <<~RUBY
      # typed: false

      class self::A
        def foo; end

        def bar
          foo
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 6 } },
      )
      response = server.pop_response.response

      assert_empty(response)
    end
  end

  def test_definitions_are_listed_for_method_with_unknown_receiver
    source = <<~RUBY
      # typed: false

      class A
        def foo; end
      end

      class B
        def foo; end
      end

      obj.foo
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 10 } },
      )
      response = server.pop_response.response

      assert_equal(2, response.size)
      response.sort_by! { |location| location.target_range.start.line }

      range = response[0].attributes[:targetRange].attributes
      range_hash = { start: range[:start].to_hash, end: range[:end].to_hash }
      assert_equal({ start: { line: 3, character: 2 }, end: { line: 3, character: 14 } }, range_hash)

      range = response[1].attributes[:targetRange].attributes
      range_hash = { start: range[:start].to_hash, end: range[:end].to_hash }
      assert_equal({ start: { line: 7, character: 2 }, end: { line: 7, character: 14 } }, range_hash)
    end
  end

  def test_definition_for_guessed_receiver_is_listed
    source = <<~RUBY
      # typed: false

      class Cheetah
        def meow; end
      end

      class Cat
        def meow; end
      end

      cat = Cat.new
      cat.meow
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 11 } },
      )
      response = server.pop_response.response

      # Only Cat#meow is listed
      assert_equal(1, response.size)
      assert_equal(7, response.first.target_range.start.line)
      assert_equal(7, response.first.target_range.end.line)
      assert_equal(2, response.first.target_range.start.character)
      assert_equal(15, response.first.target_range.end.character)
    end
  end

  def test_guessed_receiver_is_treated_as_unknown_when_no_declaration_exists
    source = <<~RUBY
      # typed: false

      class Animal
        def eat; end
      end

      class Cheetah
        def meow; end
      end

      class Cat
        def meow; end
      end

      animal = Cat.new
      animal.meow
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 7, line: 15 } },
      )
      response = server.pop_response.response

      assert_equal(2, response.size)
    end
  end

  def test_definitions_for_unknown_receiver_is_capped
    source = +"# typed: false\n"

    13.times do |i|
      source << <<~RUBY
        class Class#{i + 1}
          def foo; end
        end
      RUBY
    end
    source << "\nobj.foo"

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 41 } },
      )
      response = server.pop_response.response

      assert_equal(10, response.size)
    end
  end

  def test_definitions_are_listed_in_erb_files_as_unknown_receiver
    source = <<~ERB
      <%= foo %>
    ERB

    with_server(source, URI("/fake.erb")) do |server, uri|
      graph = server.global_state.graph
      graph.index_source(
        URI::Generic.from_path(path: "/fake/path/foo.rb").to_s, <<~RUBY, "ruby"
          class Bar
            def foo; end

            def bar; end
          end
        RUBY
      )
      graph.resolve

      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 0 } },
      )
      response = server.pop_response.response

      assert_equal(1, response.size)

      range = response[0].attributes[:targetRange].attributes
      range_hash = { start: range[:start].to_hash, end: range[:end].to_hash }
      assert_equal({ start: { line: 1, character: 2 }, end: { line: 1, character: 14 } }, range_hash)
    end
  end

  def test_definition_precision_for_methods_with_block_arguments
    source = <<~RUBY
      class Foo
        def foo(&block); end

        def argument; end
      end

      bar.foo(&:argument)
    RUBY

    # Going to definition on `argument` should not take you to the `foo` method definition
    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 12, line: 6 } },
      )
      assert_equal(3, server.pop_response.response.first.target_range.start.line)

      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 6 } },
      )
      assert_equal(1, server.pop_response.response.first.target_range.start.line)
    end
  end

  def test_definition_for_method_call_inside_arguments
    source = <<~RUBY
      class Foo
        def foo; end

        def bar(a:, b:); end

        def baz
          bar(a: foo, b: 42)
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 11, line: 6 } },
      )
      response = server.pop_response.response.first
      assert_equal(1, response.target_range.start.line)
      assert_equal(1, response.target_range.end.line)
    end
  end

  def test_inherited_class_variables
    source = <<~RUBY
      class Foo
        @@hello = 123
      end

      class Bar < Foo
        def self.hello
          @@hello
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { line: 6, character: 4 } },
      )

      response = server.pop_response.response
      assert_equal(1, response.size)
      assert_equal(1, response[0].range.start.line)
    end
  end

  def test_definition_for_global_variables
    source = <<~RUBY
      $bar &&= 1
      $bar += 1
      $foo ||= 1
      $bar, $foo = 1
      $foo = 1
      $DEBUG
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 1, line: 0 } },
      )

      response = server.pop_response.response
      response.sort_by! { |location| location.range.start.line }
      assert_equal(3, response.size)
      assert_equal(0, response[0].range.start.line)
      assert_equal(1, response[1].range.start.line)
      assert_equal(3, response[2].range.start.line)

      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 1, line: 2 } },
      )

      response = server.pop_response.response
      assert_equal(3, response.size)

      response.sort_by! { |location| location.range.start.line }
      assert_equal(2, response[0].range.start.line)
      assert_equal(3, response[1].range.start.line)
      assert_equal(4, response[2].range.start.line)
    end
  end

  def test_definition_apply_target_correction
    source = <<~RUBY
      $foo &&= 1
      $foo += 1
      $foo ||= 1
      $foo = 1
      class Foo
        @foo &&= 1
        @foo += 1
        @foo ||= 1
        @foo = 1
      end
    RUBY

    lines_with_target_correction = [0, 1, 2, 3, 5, 6, 7, 8]

    with_server(source) do |server, uri|
      lines_with_target_correction.each do |line|
        server.process_message(
          id: 1,
          method: "textDocument/definition",
          params: { textDocument: { uri: uri }, position: { character: 7, line: line } },
        )

        assert_empty(server.pop_response.response)
      end
    end
  end

  def test_definition_for_class_variables
    source = <<~RUBY
      class Foo
        def foo
          @@a ||= 1
        end

        def bar
          @@a += 5
        end

        def baz
          @@a
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 5, line: 10 } },
      )
      response = server.pop_response.response
      assert_equal(2, response.size)
      assert_equal(2, response[0].range.start.line)
      assert_equal(6, response[1].range.start.line)
    end
  end

  def test_definition_for_inherited_class_variables
    source = <<~RUBY
      module Foo
        def set_variable
          @@bar = 1
        end
      end

      class Parent
        def set_variable
          @@bar = 5
        end
      end

      class Child < Parent
        include Foo

        def do_something
          @@bar
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 16 } },
      )
      response = server.pop_response.response

      assert_equal(2, response[0].range.start.line)
      assert_equal(8, response[1].range.start.line)
    end
  end

  def test_definition_for_class_variables_in_different_context
    source = <<~RUBY
      class Foo
        @@a = 1

        class << self
          @@a = 2

          def foo
            @@a = 3
          end
        end

        def bar
          @@a = 4
        end

        def self.baz
          @@a = 5
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 1 } },
      )
      response = server.pop_response.response
      response.sort_by! { |location| location.range.start.line }

      assert_equal(1, response[0].range.start.line)
      assert_equal(4, response[1].range.start.line)
      assert_equal(7, response[2].range.start.line)
      assert_equal(12, response[3].range.start.line)
      assert_equal(16, response[4].range.start.line)
    end
  end

  def test_definition_for_instance_variables
    source = <<~RUBY
      class Foo
        def initialize
          @a = 1
        end

        def bar
          @a
        end

        def baz
          @a = 5
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 6 } },
      )
      response = server.pop_response.response.first
      assert_equal(2, response.range.start.line)

      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 10 } },
      )
      response = server.pop_response.response.first
      assert_equal(2, response.range.start.line)
    end
  end

  def test_definition_for_inherited_methods
    source = <<~RUBY
      module Foo
        module First
          def method1; end
        end

        class Bar
          def method2; end
        end

        class Baz < Bar
          include First

          def method3
            method1
            method2
          end
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 6, line: 13 } },
      )
      response = server.pop_response.response.first
      assert_equal(2, response.target_range.start.line)

      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 6, line: 14 } },
      )
      response = server.pop_response.response.first
      assert_equal(6, response.target_range.start.line)
    end
  end

  def test_definition_for_inherited_instance_variables
    source = <<~RUBY
      module Foo
        def set_ivar
          @a = 1
        end
      end

      class Parent
        def initialize
          @a = 5
        end
      end

      class Child < Parent
        include Foo

        def do_something
          @a
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 16 } },
      )
      response = server.pop_response.response

      # First location is Foo#@a
      assert_equal(2, response[0].range.start.line)
      # Second location is Parent#@a
      assert_equal(8, response[1].range.start.line)
    end
  end

  def test_definition_for_singleton_methods
    source = <<~RUBY
      class Foo
        def self.bar
        end

        class << self
          def baz; end
        end
      end

      Foo.bar
      Foo.baz
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 9 } },
      )

      response = server.pop_response.response
      assert_equal(1, response[0].target_range.start.line)

      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 10 } },
      )

      response = server.pop_response.response
      assert_equal(5, response[0].target_range.start.line)
    end
  end

  def test_definition_for_class_instance_variables
    source = <<~RUBY
      class Foo
        @a = 123

        def self.bar
          @a
        end

        class << self
          def baz
            @a
          end
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 4 } },
      )

      response = server.pop_response.response
      assert_equal(1, response[0].range.start.line)

      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 6, line: 9 } },
      )

      response = server.pop_response.response
      assert_equal(1, response[0].range.start.line)
    end
  end

  def test_definition_for_singleton_methods_through_constant_alias
    source = <<~RUBY
      module Foo
        module_function

        def bar; end
      end

      class Baz
        Qux = ::Foo

        def do_something
          Qux.bar
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 8, line: 10 } },
      )
      response = server.pop_response.response

      assert_equal(1, response.length)
      assert_equal(3, response[0].target_range.start.line)
    end
  end

  def test_definition_for_aliased_methods
    source = <<~RUBY
      class Parent
        def bar; end
      end

      class Child < Parent
        alias baz bar

        def do_something
          baz
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 8 } },
      )
      response = server.pop_response.response

      assert_equal(5, response[0].target_range.start.line)
    end
  end

  def test_definition_for_super_calls
    source = <<~RUBY
      class Parent
        def foo; end
        def bar; end
      end

      class Child < Parent
        def foo(a)
          super()
        end

        def bar
          super
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 7 } },
      )

      response = server.pop_response.response
      assert_equal(1, response[0].target_range.start.line)

      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 11 } },
      )

      response = server.pop_response.response
      assert_equal(2, response[0].target_range.start.line)
    end
  end

  def test_definition_for_super_calls_is_disabled_on_typed_true
    source = <<~RUBY
      # typed: true
      class Parent
        def foo; end
        def bar; end
      end

      class Child < Parent
        def foo(a)
          super()
        end

        def bar
          super
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 8 } },
      )

      assert_empty(server.pop_response.response)

      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 12 } },
      )

      assert_empty(server.pop_response.response)
    end
  end

  def test_definition_on_self_is_disabled_for_typed_true
    # We need this expectation to make sure the test is testing the early return inside on_call_node_enter
    # not the one inside handle_method_definition
    RubyLsp::Listeners::Definition.any_instance.expects(:not_in_dependencies?).never

    source = <<~RUBY
      # typed: true
      class Foo
        def bar
          baz
        end

        def baz
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 3 } },
      )

      assert_empty(server.pop_response.response)
    end
  end

  def test_definition_for_instance_variables_is_disabled_on_typed_strict
    source = <<~RUBY
      # typed: strict
      class Foo
        def initialize
          @something = 123 #: Integer
        end

        def baz
          @something
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 7 } },
      )

      assert_empty(server.pop_response.response)
    end
  end

  def test_definition_call_node_precision
    source = <<~RUBY
      class Foo
        def message
          "hello!"
        end
      end

      class Bar
        def with_foo(foo)
          @foo_message = foo.message
        end
      end
    RUBY

    with_server(source) do |server, uri|
      # On the `foo` receiver, we should not show any results
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 19, line: 8 } },
      )
      assert_empty(server.pop_response.response)

      # On `message`, we should
      server.process_message(
        id: 2,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 23, line: 8 } },
      )
      refute_empty(server.pop_response.response)
    end
  end

  def test_definition_does_proper_dependency_checking_for_unsaved_files_for_methods
    source = <<~RUBY
      # typed: true
      class Foo
        def bar
        end
      end

      Foo.new.bar
    RUBY

    with_server(source, URI("untitled:Untitled-1")) do |server, uri|
      # On the `foo` receiver, we should not show any results
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 8, line: 6 } },
      )
      assert_empty(server.pop_response.response)
    end
  end

  def test_definition_does_proper_dependency_checking_for_unsaved_files_for_constants
    source = <<~RUBY
      class Foo
        def bar
        end
      end

      Foo
    RUBY

    with_server(source, URI("untitled:Untitled-1")) do |server, uri|
      # On the `foo` receiver, we should not show any results
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 8, line: 0 } },
      )
      assert_empty(server.pop_response.response)
    end
  end

  def test_definition_for_implicit_self_method_call_inside_singleton_method
    source = <<~RUBY
      # typed: false

      class Foo
        def self.bar; end

        def self.baz
          bar
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 6 } },
      )

      response = server.pop_response.response
      assert_equal(1, response.length)
      assert_equal(3, response[0].target_range.start.line)
    end
  end

  def test_definition_for_method_call_inside_method_with_constant_receiver
    source = <<~RUBY
      # typed: false

      class Bar
        def self.helper; end
      end

      class Foo
        def Bar.check
          helper
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 8 } },
      )

      response = server.pop_response.response
      assert_equal(1, response.length)
      assert_equal(3, response[0].target_range.start.line)
    end
  end

  def test_definition_for_super_inside_singleton_method
    source = <<~RUBY
      class Parent
        def self.foo; end
      end

      class Child < Parent
        def self.foo
          super
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 6 } },
      )

      response = server.pop_response.response
      assert_equal(1, response.length)
      assert_equal(1, response[0].target_range.start.line)
    end
  end

  def test_definition_for_implicit_self_method_call_inside_singleton_method_with_compact_namespace
    source = <<~RUBY
      # typed: false

      module Foo; end

      class Foo::Bar
        def self.helper; end

        def self.check
          helper
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 8 } },
      )

      response = server.pop_response.response
      assert_equal(1, response.length)
      assert_equal(5, response[0].target_range.start.line)
    end
  end

  def test_super_definition_for_method_definition_with_receiver
    source = <<~RUBY
      # typed: false

      class Foo
        class << self
          # You found me!
          def bar; end
        end
      end

      class Bar < Foo
        class << self
        end
      end

      class Qux
        def Bar.bar
          super
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 16 } },
      )

      response = server.pop_response.response
      assert_equal(1, response.length)
      assert_equal(5, response[0].target_range.start.line)
    end
  end

  def test_definition_for_method_call_inside_class_singleton_block_method
    source = <<~RUBY
      # typed: false

      class Foo
        def self.bar; end

        class << self
          def baz
            bar
          end
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 6, line: 7 } },
      )

      response = server.pop_response.response
      assert_equal(1, response.length)
      assert_equal(3, response[0].target_range.start.line)
    end
  end

  def test_definition_for_instance_variable_in_method_with_constant_receiver
    source = <<~RUBY
      class Bar
        class << self; end

        @config = "default"
      end

      class Foo
        def Bar.configure
          @config
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 8 } },
      )

      # @config should resolve through Bar's singleton class, not Foo
      response = server.pop_response.response
      assert_equal(1, response.length)
      assert_equal(3, response[0].range.start.line)
    end
  end

  def test_definition_for_class_variable_in_method_with_constant_receiver
    source = <<~RUBY
      class Bar
        @@shared = 1
      end

      class Foo
        def Bar.check
          @@shared
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 6 } },
      )

      # @@shared follows lexical scope (Foo), not the receiver (Bar).
      # Since @@shared is defined in Bar but not in Foo, definition should be empty
      assert_empty(server.pop_response.response)
    end
  end

  def test_definition_for_constant_in_method_with_constant_receiver
    source = <<~RUBY
      # typed: ignore
      class Bar
        OTHER = "other"
      end

      class Foo
        MY_CONST = "hello"

        def Bar.check
          MY_CONST
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 4, line: 9 } },
      )

      # MY_CONST resolves through Foo's lexical scope, not Bar
      response = server.pop_response.response
      assert_equal(1, response.length)
      assert_equal(6, response[0].target_range.start.line)
    end
  end

  def test_definition_for_instance_variable_in_hoisted_parent_scope
    source = <<~RUBY
      module Bar; end

      module Foo
        class Bar::Baz
          class << self; end

          @var = 1

          def self.get_var
            @var
          end
        end
      end
    RUBY

    with_server(source) do |server, uri|
      server.process_message(
        id: 1,
        method: "textDocument/definition",
        params: { textDocument: { uri: uri }, position: { character: 6, line: 9 } },
      )

      # @var should resolve through Bar::Baz's singleton class, not Foo::Bar::Baz
      response = server.pop_response.response
      assert_equal(1, response.length)
      assert_equal(6, response[0].range.start.line)
    end
  end

  private

  def create_definition_addon
    Class.new(RubyLsp::Addon) do
      def create_definition_listener(response_builder, uri, nesting, dispatcher)
        klass = Class.new do
          def initialize(response_builder, uri, _, dispatcher)
            @uri = uri
            @response_builder = response_builder
            dispatcher.register(self, :on_constant_read_node_enter)
          end

          def on_constant_read_node_enter(node)
            location = node.location
            @response_builder << RubyLsp::Interface::Location.new(
              uri: "file:///generated_by_addon.rb",
              range: RubyLsp::Interface::Range.new(
                start: RubyLsp::Interface::Position.new(
                  line: location.start_line - 1,
                  character: location.start_column,
                ),
                end: RubyLsp::Interface::Position.new(line: location.end_line - 1, character: location.end_column),
              ),
            )
          end
        end

        klass.new(response_builder, uri, nesting, dispatcher)
      end

      def activate(global_state, outgoing_queue); end

      def deactivate; end

      def name; end

      def version
        "0.1.0"
      end
    end
  end
end

// SPDX-License-Identifier: GPL-3.0-or-later

/// The Ruby script that reads a Brewfile without running it.
///
/// Prism is the parser of Ruby itself: it gives the tree of a file and runs nothing. brew reads a Brewfile with it too,
/// to remove an entry (`bundle/remover.rb:34`, Homebrew 7.0.22).
enum BrewfileScript {
    /// Takes the path of the file, and prints a `BrewfileSyntax` as JSON.
    ///
    /// A statement with no `call` is any other Ruby code. Only the direct statements of the file are described: what is
    /// inside a block or a condition belongs to its statement.
    static let source = #"""
        require "prism"
        require "json"

        EXITS = %i[exit exit! abort raise fail throw exec].freeze

        # Text in quotes, with no code and no escape in it.
        def plain?(node)
          node.is_a?(Prism::StringNode) && ["\"", "'"].include?(node.opening) && !node.content.include?("\\")
        end

        def value?(node)
          case node
          when Prism::TrueNode, Prism::FalseNode, Prism::IntegerNode, Prism::SymbolNode then true
          when Prism::StringNode then plain?(node)
          when Prism::ArrayNode then node.elements.all? { |element| value?(element) }
          when Prism::HashNode then node.elements.all? { |element| option?(element) }
          else false
          end
        end

        # `key: value`, not `:key => value`.
        def option?(node)
          return false unless node.is_a?(Prism::AssocNode) && node.operator_loc.nil?

          node.key.is_a?(Prism::SymbolNode) && value?(node.value)
        end

        # `brew "a", pin: true`
        def call(node)
          return unless node.is_a?(Prism::CallNode)
          return if node.receiver || node.block || node.opening_loc || node.arguments.nil?

          texts = node.arguments.arguments.dup
          options = texts.last.is_a?(Prism::KeywordHashNode) ? texts.pop.elements : []
          return unless texts.all? { |text| plain?(text) } && options.all? { |option| option?(option) }

          {
            name: node.name,
            texts: texts.map(&:unescaped),
            options: options.map do |option|
              { key: option.key.unescaped, isTrue: option.value.is_a?(Prism::TrueNode) }
            end,
          }
        end

        # The same, with `if x` or `unless x` after it.
        def conditional_call(node)
          case node
          when Prism::IfNode, Prism::UnlessNode
            body = node.statements&.body
            # The statement comes first only when the condition follows it: not in `if x … end`, nor in `x ? a : b`.
            return if body.nil? || body.first.location.start_offset != node.location.start_offset

            call(body.first)&.merge(condition: { test: node.predicate.slice, isUnless: node.is_a?(Prism::UnlessNode) })
          else call(node)
          end
        end

        # The first line with something that can end the file early, even in a method.
        def exit_line(program)
          nodes = [program]
          lines = []
          while (node = nodes.pop)
            case node
            when Prism::ReturnNode then lines << node.location.start_line
            # A call starts at its receiver, which can be lines above the word.
            when Prism::CallNode then lines << node.message_loc.start_line if EXITS.include?(node.name)
            end
            nodes.concat(node.compact_child_nodes)
          end
          lines.min
        end

        def read(source)
          # "current": the syntax of the Ruby that runs this script, which is brew's.
          result = Prism.parse(source, version: "current")
          return { otherEncoding: {} } unless [Encoding::UTF_8, Encoding::US_ASCII].include?(result.encoding)

          line = result.errors.map { |error| error.location.start_line }.min
          return { invalidRuby: { line: line } } if line

          line = exit_line(result.value)
          return { earlyExit: { line: line } } if line

          body = result.value.statements.body
          list = body.each_with_index.map do |node, index|
            before = index.positive? ? body[index - 1].location.end_line : 0
            after = body[index + 1]&.location&.start_line
            is_alone = before != node.location.start_line && after != node.location.end_line
            { line: node.location.start_line, call: is_alone ? conditional_call(node) : nil }
          end
          { statements: { list: list } }
        end

        puts JSON.generate(read(File.binread(ARGV.fetch(0)).force_encoding(Encoding::UTF_8)))
        """#
}

/// What the script answers.
enum BrewfileSyntax: Decodable {
    case otherEncoding
    case invalidRuby(line: Int)
    case earlyExit(line: Int)
    case statements(list: [BrewfileStatement])
}

/// A direct statement of the file.
struct BrewfileStatement: Decodable {
    /// `NAME "text", key: value if TEST`
    struct Call: Decodable {
        let name: String
        let texts: [String]
        let options: [Option]
        let condition: Condition?
    }

    struct Option: Decodable {
        let key: String
        let isTrue: Bool
    }

    struct Condition: Decodable {
        /// As written in the file.
        let test: String
        let isUnless: Bool
    }

    /// The first one, starting at 1.
    let line: Int
    /// Nil for any other Ruby code.
    let call: Call?
}

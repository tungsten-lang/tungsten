# A line-oriented console for the guest VM. Evaluation shares the binding
# across commands, including any locals introduced in the session.
module IRB
  def self.start_session(context, input: $stdin, output: $stdout)
    interactive = input.tty?
    source = +""
    line_number = 1
    while true
      if interactive
        output.print(source.empty? ? "irb> " : "...> ")
        output.flush
      end
      line = input.gets
      break unless line
      output.print(line) unless interactive
      break if source.empty? && %w[quit exit].include?(line.strip)
      source << line
      begin
        value = context.eval(source, "(irb)", line_number)
        output.puts(value.inspect)
      rescue SyntaxError => error
        next if error.message.match?(/got eof|unexpected token eof|unterminated/)
        output.puts(error.message)
      rescue StandardError => error
        output.puts("#{error.class}: #{error.message}")
      end
      line_number += source.lines.length
      source = +""
    end
    nil
  end

  def self.start
    start_session(TOPLEVEL_BINDING)
  end
end

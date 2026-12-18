# StringIO has no terminal state or echo to disable.
require "stringio"

class StringIO
  def getch(**options)
    getc
  end

  def getpass(prompt = nil)
    $stderr.print(prompt) if prompt
    gets&.chomp
  ensure
    $stderr.puts
  end
end

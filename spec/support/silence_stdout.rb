# frozen_string_literal: true

# Tag examples or groups with :silence_stdout when the code under test is chatty by design (e.g. rake tasks
# reporting their progress), so that passing specs print nothing.
#
# This redirects the file descriptor rather than replacing $stdout, because native libraries (e.g. libzim) write
# to it directly. `expect { ... }.to output(...).to_stdout` still works inside such examples.
RSpec.configure do |config|
  config.around(:each, :silence_stdout) do |example|
    original = $stdout.dup
    $stdout.reopen(File::NULL, 'w')
    example.run
  ensure
    $stdout.reopen(original)
    original.close
  end
end

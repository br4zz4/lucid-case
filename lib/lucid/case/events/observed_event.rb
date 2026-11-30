module Lucid
  class Case
    module Events
      # What an observer (and a +stale_on+ mapping) receives: the Event with the +input+ and +content+ of the case,
      # in process and unserialized. It is never stored or delivered.
      #
      # @api public
      ObservedEvent = Struct.new(:id, :kind, :name, :source, :step, :type, :success, :input, :content, :context, :occurred_at, keyword_init: true) do
        def success?
          success ? true : false
        end
      end
    end
  end
end

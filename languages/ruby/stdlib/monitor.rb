# Re-entrant locking on top of the VM's fiber-owned Mutex. A condition
# wait releases the mutex once, preserving the caller's nesting depth.
module MonitorMixin
  class ConditionVariable
    def initialize(monitor)
      @monitor = monitor
      @condition = Thread::ConditionVariable.new
    end

    def signal
      @monitor.__send__(:mon_check_owner)
      @condition.signal
    end

    def broadcast
      @monitor.__send__(:mon_check_owner)
      @condition.broadcast
    end

    def wait(timeout = nil)
      @monitor.__send__(:mon_wait, @condition, timeout)
    end

    def wait_until
      wait until yield
    end

    def wait_while
      wait while yield
    end
  end

  def self.extend_object(obj)
    super
    obj.__send__(:mon_initialize)
  end

  def mon_enter
    @mon_mutex.lock unless mon_owned?
    @mon_depth += 1
    nil
  end

  def mon_try_enter
    return false unless mon_owned? || @mon_mutex.try_lock
    @mon_depth += 1
    true
  end
  alias try_mon_enter mon_try_enter

  def mon_exit
    mon_check_owner
    @mon_depth -= 1
    @mon_mutex.unlock if @mon_depth.zero?
    nil
  end

  def mon_locked?
    @mon_mutex.locked?
  end

  def mon_owned?
    @mon_mutex.owned?
  end

  def mon_synchronize
    mon_enter
    begin
      yield
    ensure
      mon_exit
    end
  end
  alias synchronize mon_synchronize

  def new_cond
    ConditionVariable.new(self)
  end

  private

  def initialize(...)
    super
    mon_initialize
  end

  def mon_initialize
    raise ThreadError, "already initialized" if @mon_owner_id == object_id
    @mon_mutex = Thread::Mutex.new
    @mon_depth = 0
    @mon_owner_id = object_id
  end

  def mon_check_owner
    raise ThreadError, "current fiber not owner" unless mon_owned?
  end

  def mon_wait(condition, timeout)
    mon_check_owner
    saved_depth = @mon_depth
    @mon_depth = 0
    begin
      condition.wait(@mon_mutex, timeout)
      true
    ensure
      @mon_depth = saved_depth
    end
  end
end

class Monitor
  include MonitorMixin
  alias enter mon_enter
  alias try_enter mon_try_enter
  alias exit mon_exit

  def initialize
    mon_initialize
  end
end

require "etc.so"

module Etc
  DARWIN = RUBY_PLATFORM.include?("darwin")
  fields = [:name, :passwd, :uid, :gid, :gecos, :dir, :shell]
  fields.concat([:change, :uclass, :expire]) if DARWIN
  Passwd = Struct.new(*fields)
  Group = Struct.new(:name, :passwd, :gid, :mem)

  # sysconf/confstr selectors are ABI constants, not the queried values.
  names = %w[SC_ARG_MAX SC_CHILD_MAX SC_HOST_NAME_MAX SC_LOGIN_NAME_MAX
             SC_NGROUPS_MAX SC_CLK_TCK SC_OPEN_MAX SC_PAGESIZE SC_RE_DUP_MAX
             SC_STREAM_MAX SC_SYMLOOP_MAX SC_TTY_NAME_MAX SC_TZNAME_MAX
             SC_VERSION SC_NPROCESSORS_ONLN CS_PATH]
  if DARWIN
    selectors = [1, 2, 72, 73, 4, 3, 5, 29, 16, 26, 120, 101, 27, 8, 58, 1]
  else
    selectors = [0, 1, 180, 71, 3, 2, 4, 30, 44, 5, 173, 72, 6, 29, 84, 0]
  end
  names.each_with_index { |name, i| const_set(name, selectors[i]) }
  SC_PAGE_SIZE = SC_PAGESIZE

  module_function

  def uname
    EtcNative.uname
  end

  def sysconf(id)
    EtcNative.sysconf(id)
  end

  def confstr(id)
    EtcNative.confstr(id)
  end

  def nprocessors
    return EtcNative.nprocessors if EtcNative.respond_to?(:nprocessors)
    sysconf(SC_NPROCESSORS_ONLN) || 1
  end

  def systmpdir
    "/tmp"
  end

  def sysconfdir
    "/etc"
  end

  def getlogin
    EtcNative.getlogin || ENV["USER"]
  end

  def getpwuid(uid = Process.uid)
    Passwd.new(*EtcNative.getpwuid(uid))
  end

  def getgrgid(gid = Process.gid)
    Group.new(*EtcNative.getgrgid(gid))
  end

  def getpwnam(name)
    Passwd.new(*EtcNative.getpwnam(name))
  end

  def getgrnam(name)
    Group.new(*EtcNative.getgrnam(name))
  end

  def setpwent
    EtcNative.setpwent
  end

  def endpwent
    EtcNative.endpwent
  end

  def setgrent
    EtcNative.setgrent
  end

  def endgrent
    EtcNative.endgrent
  end

  def getpwent
    row = EtcNative.getpwent
    Passwd.new(*row) if row
  end

  def getgrent
    row = EtcNative.getgrent
    Group.new(*row) if row
  end

  def passwd
    return getpwent unless block_given?
    raise RuntimeError, "parallel passwd iteration" if @reading_passwd
    @reading_passwd = true
    begin
      setpwent
      while (record = getpwent)
        yield record
      end
    ensure
      endpwent
      @reading_passwd = false
    end
  end

  def group
    return getgrent unless block_given?
    raise RuntimeError, "parallel group iteration" if @reading_group
    @reading_group = true
    begin
      setgrent
      while (record = getgrent)
        yield record
      end
    ensure
      endgrent
      @reading_group = false
    end
  end

  def Passwd.each(&block)
    return enum_for(:each) unless block
    Etc.passwd(&block)
    self
  end

  def Group.each(&block)
    return enum_for(:each) unless block
    Etc.group(&block)
    self
  end
end

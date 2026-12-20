defmodule ExVirt.Domain do
  @moduledoc """
  One guest, as a process whose state is the guest's own.

  `start_link/1` opens a connection, creates a transient domain from the XML
  it is given, and registers for that domain's lifecycle events. From then on
  the daemon drives this process: a guest that pauses moves it to `:paused`,
  one that stops moves it to `:shutoff`. Nothing polls.

  The states are libvirt's, from `ExVirt.Constants.DomainState`: `:running`,
  `:paused`, `:shutdown`, `:shutoff`, `:crashed`, `:pmsuspended`, and
  `:opening` while the connection comes up.

  ## The guest lives as long as the process

  The domain is created with `:start_autodestroy`, which tells the daemon to
  destroy it when the connection that created it closes. This process owns
  that connection, so a guest cannot outlive the process that manages it, and
  nothing has to clean up after a crash.

  Pass `:flags` without `:start_autodestroy` and that stops being true. The
  domain then outlives this process, and destroying it is the caller's.

  ## Asking

  There are no notifications. `state/1` answers with the state name, and a
  caller watching for a change polls it. The events the connection delivers
  are for this process alone.

  An operation is answered by the state it is valid in, so suspending a guest
  that is already paused comes back as `{:error, {:invalid_state, :paused}}`
  rather than reaching the daemon. A call does not move the state itself: the
  move happens when the daemon reports it, so what `state/1` says is always
  what the daemon last said.

  ## When the guest is gone

  A transient domain that reaches `:shutoff` or `:crashed` no longer exists.
  This process stays in that state rather than exiting, so a caller can still
  ask what became of it, and stopping it is the caller's to do.
  """

  @behaviour :gen_statem

  alias ExVirt.Constants.DomainCreateFlags
  alias ExVirt.Constants.DomainEventType
  alias ExVirt.Constants.DomainState
  alias ExVirt.RPC.Connection
  alias ExVirt.RPC.Remote

  @enforce_keys [:connection]
  defstruct [:connection, :domain, :xml, :flags, :call_timeout]

  @opaque t :: %__MODULE__{}

  @live [:running, :paused, :shutdown, :pmsuspended]

  @doc """
  Creates a guest from `:xml` and follows it.

  ## Options

    * `:socket` - path of the daemon's unix socket. Required.
    * `:uri` - the URI the daemon opens. Required.
    * `:xml` - the domain to create. Required.
    * `:flags` - members of `ExVirt.Constants.DomainCreateFlags`. Defaults to
      `[:start_autodestroy]`, which ties the guest's life to this process.
    * `:name` - a name to register the process under.
    * `:call_timeout` - how long each procedure waits. Defaults to 10000.

  """
  @spec start_link(keyword()) :: :gen_statem.start_ret()
  def start_link(opts) do
    {name, opts} = Keyword.pop(opts, :name)

    case name do
      nil -> :gen_statem.start_link(__MODULE__, opts, [])
      name -> :gen_statem.start_link({:local, name}, __MODULE__, opts, [])
    end
  end

  @doc """
  The state the daemon last reported.
  """
  @spec state(:gen_statem.server_ref()) :: atom()
  def state(domain), do: :gen_statem.call(domain, :state)

  @doc """
  The reference the daemon knows this guest by.

  Hand it to a procedure this module does not wrap, over `connection/1`.
  """
  @spec domain(:gen_statem.server_ref()) :: map()
  def domain(domain), do: :gen_statem.call(domain, :domain)

  @doc """
  The connection this guest is managed over.

  Everything else here goes through it. Reach for it where a procedure has no
  function of its own, and remember that closing it destroys the guest.
  """
  @spec connection(:gen_statem.server_ref()) :: pid()
  def connection(domain), do: :gen_statem.call(domain, :connection)

  @doc """
  The guest's current XML.

  `flags` are members of `ExVirt.Constants.DomainXMLFlags`.
  """
  @spec xml(:gen_statem.server_ref(), [atom()]) :: {:ok, String.t()} | {:error, term()}
  def xml(domain, flags \\ []), do: :gen_statem.call(domain, {:xml, flags})

  @doc """
  Pauses a running guest. It stops using CPU and keeps its memory.
  """
  @spec suspend(:gen_statem.server_ref()) :: :ok | {:error, term()}
  def suspend(domain), do: :gen_statem.call(domain, :suspend)

  @doc """
  Resumes a paused guest.
  """
  @spec resume(:gen_statem.server_ref()) :: :ok | {:error, term()}
  def resume(domain), do: :gen_statem.call(domain, :resume)

  @doc """
  Asks the guest to shut itself down.

  The guest has to cooperate, so this returns before anything has happened and
  may achieve nothing at all. `destroy/1` does not ask.
  """
  @spec shutdown(:gen_statem.server_ref()) :: :ok | {:error, term()}
  def shutdown(domain), do: :gen_statem.call(domain, :shutdown)

  @doc """
  Asks the guest to reboot. It has to cooperate, as with `shutdown/1`.
  """
  @spec reboot(:gen_statem.server_ref()) :: :ok | {:error, term()}
  def reboot(domain), do: :gen_statem.call(domain, :reboot)

  @doc """
  Stops the guest at once, without asking it.
  """
  @spec destroy(:gen_statem.server_ref()) :: :ok | {:error, term()}
  def destroy(domain), do: :gen_statem.call(domain, :destroy)

  @impl :gen_statem
  def callback_mode, do: [:state_functions, :state_enter]

  @impl :gen_statem
  def init(opts) do
    {:ok, connection} =
      Connection.start_link(
        socket: Keyword.fetch!(opts, :socket),
        uri: Keyword.fetch!(opts, :uri)
      )

    # Linked, so a connection that crashes takes this with it. Monitored as
    # well, because a connection also stops *normally* when the daemon closes
    # the socket, and a link says nothing about that. Either way the guest is
    # gone, so there is nothing left to manage.
    _ = Process.monitor(connection)

    data = %__MODULE__{
      connection: connection,
      xml: Keyword.fetch!(opts, :xml),
      flags: Keyword.get(opts, :flags, [:start_autodestroy]),
      call_timeout: Keyword.get(opts, :call_timeout, 10_000)
    }

    # The work of opening cannot happen in the enter callback, which may not
    # change state, so it arrives as an event instead.
    {:ok, :opening, data, {:next_event, :internal, :open}}
  end

  @impl :gen_statem
  def terminate(_reason, _state, %__MODULE__{connection: connection}) do
    # Closing destroys the guest, where it was created with autodestroy.
    if Process.alive?(connection), do: Connection.close(connection)
    :ok
  end

  ## opening

  @doc false
  def opening(:enter, _old, _data), do: :keep_state_and_data

  def opening(:internal, :open, data) do
    with {:ok, %{dom: dom}} <- create(data),
         data = %{data | domain: dom},
         :ok <- register(data),
         {:ok, state} <- initial_state(data) do
      {:next_state, state, data}
    else
      {:error, reason} -> {:stop, reason}
    end
  end

  # Nothing can be answered before the guest exists, and entering takes no
  # measurable time, so a caller arriving here only has to wait.
  def opening({:call, _from}, _request, _data), do: {:keep_state_and_data, [:postpone]}

  def opening(:info, {:DOWN, _ref, :process, pid, reason}, %__MODULE__{connection: pid}) do
    {:stop, reason}
  end

  def opening(:info, _message, _data), do: :keep_state_and_data

  ## the states a guest reports

  for state <- [:running, :paused, :shutdown, :shutoff, :crashed, :pmsuspended, :nostate] do
    @doc false
    def unquote(state)(:enter, _old, _data), do: :keep_state_and_data

    def unquote(state)(:info, {:ex_virt_event, Remote.DomainEvents.CallbackLifecycle, event}, data) do
      lifecycle(unquote(state), event, data)
    end

    def unquote(state)(:info, {:DOWN, _ref, :process, pid, reason}, %__MODULE__{connection: pid}) do
      {:stop, reason}
    end

    def unquote(state)(:info, _message, _data), do: :keep_state_and_data

    def unquote(state)({:call, from}, request, data) do
      handle(unquote(state), request, from, data)
    end
  end

  ## requests

  defp handle(state, request, from, data) do
    case answer(state, request, data) do
      {:reply, reply} -> {:keep_state_and_data, [{:reply, from, reply}]}
      :invalid -> {:keep_state_and_data, [{:reply, from, {:error, {:invalid_state, state}}}]}
    end
  end

  defp answer(state, request, data) do
    case request do
      :state -> {:reply, state}
      :domain -> {:reply, data.domain}
      :connection -> {:reply, data.connection}
      {:xml, flags} -> live(state, fn -> get_xml(data, flags) end)
      :suspend -> only(state, [:running], fn -> run(data, Remote.Domain.Suspend, %{}) end)
      :resume -> only(state, [:paused], fn -> run(data, Remote.Domain.Resume, %{}) end)
      :shutdown -> only(state, [:running], fn -> run(data, Remote.Domain.Shutdown, %{}) end)
      :reboot -> only(state, [:running], fn -> run(data, Remote.Domain.Reboot, %{flags: 0}) end)
      :destroy -> live(state, fn -> run(data, Remote.Domain.Destroy, %{}) end)
    end
  end

  defp only(state, states, fun) do
    if state in states, do: {:reply, fun.()}, else: :invalid
  end

  defp live(state, fun), do: only(state, @live, fun)

  defp run(data, procedure, args) do
    case Connection.call(data.connection, procedure, Map.put(args, :dom, data.domain), data.call_timeout) do
      {:ok, _value} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp get_xml(data, flags) do
    args = %{dom: data.domain, flags: ExVirt.Constants.DomainXMLFlags.bitmask(flags)}

    case Connection.call(data.connection, Remote.Domain.GetXmlDesc, args, data.call_timeout) do
      {:ok, %{xml: xml}} -> {:ok, xml}
      {:error, reason} -> {:error, reason}
    end
  end

  ## opening steps

  defp create(data) do
    Connection.call(
      data.connection,
      Remote.Domain.CreateXml,
      %{xml_desc: data.xml, flags: DomainCreateFlags.bitmask(data.flags)},
      data.call_timeout
    )
  end

  # Registered for this domain rather than for all of them: a session URI lets
  # a connection see every guest its user owns, and only one of them is ours.
  defp register(data) do
    args = %{
      eventID: ExVirt.Constants.DomainEventID.value(:lifecycle),
      dom: data.domain
    }

    case Connection.call(data.connection, Remote.Connect.DomainEventCallbackRegisterAny, args, data.call_timeout) do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  # Asked after registering, so an event that arrived in between is answered
  # by this rather than lost.
  defp initial_state(data) do
    args = %{dom: data.domain, flags: 0}

    case Connection.call(data.connection, Remote.Domain.GetState, args, data.call_timeout) do
      {:ok, %{state: state}} -> {:ok, DomainState.member(state)}
      {:error, reason} -> {:error, reason}
    end
  end

  ## events

  defp lifecycle(current, event, data) do
    case next_state(event.msg.event) do
      ^current -> :keep_state_and_data
      nil -> :keep_state_and_data
      next -> {:next_state, next, data}
    end
  end

  # `:defined` and `:undefined` say whether the daemon keeps the guest's
  # configuration, which says nothing about whether it is running.
  defp next_state(event) do
    case DomainEventType.member(event) do
      :started -> :running
      :resumed -> :running
      :suspended -> :paused
      :stopped -> :shutoff
      :shutdown -> :shutdown
      :crashed -> :crashed
      :pmsuspended -> :pmsuspended
      _other -> nil
    end
  end
end

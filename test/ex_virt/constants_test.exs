defmodule ExVirt.ConstantsTest do
  use ExUnit.Case, async: true

  alias ExVirt.Constants

  describe "generated modules" do
    test "carry the values libvirt's headers give" do
      assert Constants.DomainXMLFlags.value(:secure) == 1
      assert Constants.DomainXMLFlags.value(:inactive) == 2
      assert Constants.DomainXMLFlags.value(:update_cpu) == 4
      assert Constants.DomainXMLFlags.value(:migratable) == 8
    end

    test "number a plain enumeration from zero" do
      assert Constants.DomainState.value(:nostate) == 0
      assert Constants.DomainState.value(:running) == 1
      assert Constants.DomainState.member(1) == :running
    end

    test "read a member whose value a later header defines" do
      # VIR_DOMAIN_SNAPSHOT_XML_SECURE is VIR_DOMAIN_XML_SECURE, which
      # libvirt-domain.h declares after libvirt-domain-snapshot.h reaches it.
      assert Constants.DomainSnapshotXMLFlags.value(:secure) ==
               Constants.DomainXMLFlags.value(:secure)
    end

    test "leave a member of an enumeration holding one a name of its own" do
      assert Constants.DomainNostateReason.members() == [:unknown]
    end

    test "combine the flags of a bitmask" do
      assert Constants.DomainXMLFlags.bitmask([]) == 0
      assert Constants.DomainXMLFlags.bitmask([:inactive]) == 2
      assert Constants.DomainXMLFlags.bitmask([:inactive, :secure]) == 3
    end

    test "read the members back out of a bitmask" do
      assert Constants.DomainXMLFlags.members(0) == []
      assert Constants.DomainXMLFlags.members(2) == [:inactive]
      assert Constants.DomainXMLFlags.members(3) == [:secure, :inactive]
    end

    test "leave a member valued zero out of a bitmask it cannot be in" do
      assert :none in Constants.DomainCreateFlags.members()
      assert Constants.DomainCreateFlags.members(0) == []
      assert Constants.DomainCreateFlags.members(2) == [:start_autodestroy]
    end

    test "raise on a bit no member claims" do
      assert_raise ArgumentError, ~r/no member for 1024/, fn ->
        Constants.DomainXMLFlags.members(1024)
      end
    end

    test "give a bitmask only to an enumeration of flags" do
      # `function_exported?/3` reports false for a module nothing has loaded
      # yet, which leaves both of these answering by the order the suite runs.
      Code.ensure_loaded!(Constants.DomainXMLFlags)
      Code.ensure_loaded!(Constants.DomainState)

      assert function_exported?(Constants.DomainXMLFlags, :bitmask, 1)
      refute function_exported?(Constants.DomainState, :bitmask, 1)
    end

    test "raise on a member no enumeration carries" do
      # `Process.get/2` hides the value from the type checker, which reads the
      # spec and would reject this call while compiling rather than leaving it
      # to fail here.
      member = Process.get(:unused, :nope)

      assert_raise FunctionClauseError, fn -> Constants.DomainXMLFlags.value(member) end
    end
  end

  describe "enumerations/0" do
    test "lists every enumeration of the headers" do
      assert length(Constants.enumerations()) == 175
    end

    test "gives each one a module implementing ExVirt.Constants.Enum" do
      broken =
        for name <- Constants.enumerations(),
            {:ok, module} = Constants.fetch_module(name),
            Code.ensure_loaded!(module),
            behaviours = module.__info__(:attributes)[:behaviour] || [],
            ExVirt.Constants.Enum not in behaviours,
            do: name

      assert broken == []
    end

    test "reads the error enumerations libvirt keeps in virterror.h" do
      assert Constants.ErrorNumber.member(42) == :err_no_domain
      assert Constants.ErrorLevel.member(2) == :error
      assert Constants.ErrorDomain.member(10) == :qemu
    end

    test "names every module after the enumeration without the vir" do
      assert Constants.fetch_module("virDomainXMLFlags") == {:ok, Constants.DomainXMLFlags}
      assert Constants.fetch_module("virDomainState") == {:ok, Constants.DomainState}
      assert Constants.fetch_module("virNope") == :error
    end

    test "round trips every combination of flags through its bitmask" do
      broken =
        for name <- Constants.enumerations(),
            String.ends_with?(name, "Flags"),
            {:ok, module} = Constants.fetch_module(name),
            set = Enum.reject(module.members(), &(module.value(&1) == 0)),
            module.members(module.bitmask(set)) != set,
            do: {name, set, module.members(module.bitmask(set))}

      assert broken == []
    end

    test "round trips every member through its value" do
      broken =
        for name <- Constants.enumerations(),
            {:ok, module} = Constants.fetch_module(name),
            member <- module.members(),
            module.member(module.value(member)) not in module.members(),
            do: {name, member}

      assert broken == []
    end
  end
end

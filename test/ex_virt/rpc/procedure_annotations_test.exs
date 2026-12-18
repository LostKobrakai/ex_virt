defmodule ExVirt.RPC.ProcedureAnnotationsTest do
  use ExUnit.Case, async: true

  alias ExVirt.RPC.ProcedureAnnotations

  @source """
  enum remote_procedure {
      /**
       * @generate: both
       * @acl: domain:read
       */
      REMOTE_PROC_DOMAIN_GET_INFO = 16,

      /**
       * @generate: both
       * @readstream: 2
       * @acl: domain:open_device
       */
      REMOTE_PROC_DOMAIN_OPEN_CONSOLE = 201,

      /**
       * @generate: both
       * @acl: domain:read
       * @acl: domain:write:VIR_DOMAIN_VCPU_GUEST
       */
      REMOTE_PROC_DOMAIN_GET_VCPUS_FLAGS = 200,

      REMOTE_PROC_WITHOUT_ANNOTATIONS = 7
  };
  """

  test "keys the annotations by the name the block precedes" do
    annotations = ProcedureAnnotations.parse(@source)

    assert Map.keys(annotations) |> Enum.sort() == [
             :REMOTE_PROC_DOMAIN_GET_INFO,
             :REMOTE_PROC_DOMAIN_GET_VCPUS_FLAGS,
             :REMOTE_PROC_DOMAIN_OPEN_CONSOLE
           ]
  end

  test "reads the annotations of one procedure in the order of the source" do
    assert ProcedureAnnotations.parse(@source)[:REMOTE_PROC_DOMAIN_OPEN_CONSOLE] == [
             generate: "both",
             readstream: "2",
             acl: "domain:open_device"
           ]
  end

  test "keeps every value of a key that repeats" do
    annotations = ProcedureAnnotations.parse(@source)[:REMOTE_PROC_DOMAIN_GET_VCPUS_FLAGS]

    assert Keyword.get_values(annotations, :acl) == [
             "domain:read",
             "domain:write:VIR_DOMAIN_VCPU_GUEST"
           ]

    assert Keyword.get_values(annotations, :generate) == ["both"]
  end

  test "leaves out an entry without a block" do
    refute Map.has_key?(ProcedureAnnotations.parse(@source), :REMOTE_PROC_WITHOUT_ANNOTATIONS)
  end

  test "reads a value written without the space after the colon" do
    source = """
    /**
     * @generate:both
     */
    REMOTE_PROC_A = 1,
    """

    assert ProcedureAnnotations.parse(source) == %{REMOTE_PROC_A: [generate: "both"]}
  end

  test "reads a value that holds spaces" do
    source = """
    /**
     * @acl: domain:read some note
     */
    REMOTE_PROC_A = 1,
    """

    assert ProcedureAnnotations.parse(source) == %{REMOTE_PROC_A: [acl: "domain:read some note"]}
  end

  test "ignores a block that no entry follows" do
    source = """
    /**
     * @generate: both
     */
    struct remote_thing {
        int a;
    };
    """

    assert ProcedureAnnotations.parse(source) == %{}
  end

  test "ignores a comment that is not a doc comment" do
    source = """
    /*
     * @generate: both
     */
    REMOTE_PROC_A = 1,
    """

    assert ProcedureAnnotations.parse(source) == %{}
  end

  test "ignores a block that holds no annotation" do
    source = """
    /**
     * Each function must be preceded by a comment.
     */
    REMOTE_PROC_A = 1,
    """

    assert ProcedureAnnotations.parse(source) == %{REMOTE_PROC_A: []}
  end

  test "reads an empty description" do
    assert ProcedureAnnotations.parse("") == %{}
  end

  describe "parse_file/1" do
    @tag :tmp_dir
    test "reads the annotations from disk", %{tmp_dir: tmp_dir} do
      path = Path.join(tmp_dir, "example.x")
      File.write!(path, "/**\n * @generate: none\n */\nREMOTE_PROC_A = 1,\n")

      assert ProcedureAnnotations.parse_file(path) == {:ok, %{REMOTE_PROC_A: [generate: "none"]}}
    end

    test "passes on the reason a file cannot be read" do
      assert ProcedureAnnotations.parse_file("does/not/exist.x") == {:error, :enoent}
    end
  end
end

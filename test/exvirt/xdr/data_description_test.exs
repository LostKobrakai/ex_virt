defmodule ExVirt.XDR.DataDescriptionTest do
  use ExUnit.Case, async: true

  alias ExVirt.XDR.DataDescription

  defp parse!(source) do
    assert {:ok, definitions} = DataDescription.parse(source)
    definitions
  end

  describe "constants" do
    test "reads a decimal, a hexadecimal and an octal constant" do
      assert parse!("const A = 10; const B = 0x10; const C = 010;") == [
               {:const, :A, 10},
               {:const, :B, 16},
               {:const, :C, 8}
             ]
    end

    test "reads a negative constant" do
      assert parse!("const A = -1;") == [{:const, :A, -1}]
    end

    test "leaves a constant named by another constant unresolved" do
      assert parse!("const A = VIR_UUID_BUFLEN;") == [
               {:const, :A, {:identifier, :VIR_UUID_BUFLEN}}
             ]
    end
  end

  describe "enumerations" do
    test "reads the entries in order" do
      source = """
      enum colour {
          RED = 0,
          GREEN = 1,
          BLUE = 2
      };
      """

      assert parse!(source) == [{:enum, :colour, [RED: 0, GREEN: 1, BLUE: 2]}]
    end

    test "leaves an entry named by a constant unresolved" do
      assert parse!("enum e { A = SOME_MAX };") == [
               {:enum, :e, [A: {:identifier, :SOME_MAX}]}
             ]
    end
  end

  describe "structures" do
    test "reads every scalar type" do
      source = """
      struct s {
          int a;
          unsigned int b;
          hyper c;
          unsigned hyper d;
          float e;
          double f;
          quadruple g;
          bool h;
      };
      """

      assert [{:struct, :s, declarations}] = parse!(source)

      assert declarations == [
               {:declaration, :a, :int},
               {:declaration, :b, :unsigned_int},
               {:declaration, :c, :hyper},
               {:declaration, :d, :unsigned_hyper},
               {:declaration, :e, :float},
               {:declaration, :f, :double},
               {:declaration, :g, :quadruple},
               {:declaration, :h, :bool}
             ]
    end

    test "reads the types rpcgen takes from C" do
      source = """
      struct s {
          char a;
          unsigned char b;
          short c;
          unsigned short d;
          long e;
          unsigned long f;
      };
      """

      assert [{:struct, :s, declarations}] = parse!(source)

      assert declarations == [
               {:declaration, :a, :char},
               {:declaration, :b, :unsigned_char},
               {:declaration, :c, :short},
               {:declaration, :d, :unsigned_short},
               {:declaration, :e, :long},
               {:declaration, :f, :unsigned_long}
             ]
    end

    test "reads opaque, string, array and optional declarations" do
      source = """
      struct s {
          opaque a[16];
          opaque b<64>;
          opaque c<>;
          string d<128>;
          string e<>;
          int f[4];
          int g<8>;
          int *h;
          other i;
          other *j;
      };
      """

      assert [{:struct, :s, declarations}] = parse!(source)

      assert declarations == [
               {:declaration, :a, {:opaque, {:fixed, 16}}},
               {:declaration, :b, {:opaque, {:variable, 64}}},
               {:declaration, :c, {:opaque, {:variable, :unbounded}}},
               {:declaration, :d, {:string, 128}},
               {:declaration, :e, {:string, :unbounded}},
               {:declaration, :f, {:array, :int, {:fixed, 4}}},
               {:declaration, :g, {:array, :int, {:variable, 8}}},
               {:declaration, :h, {:optional, :int}},
               {:declaration, :i, {:named, :other}},
               {:declaration, :j, {:optional, {:named, :other}}}
             ]
    end

    test "reads a void declaration" do
      assert parse!("struct s { void; };") == [{:struct, :s, [:void]}]
    end

    test "reads a nested definition" do
      source = """
      struct outer {
          struct { int a; } inner;
          enum { A = 0 } tag;
      };
      """

      assert [{:struct, :outer, declarations}] = parse!(source)

      assert declarations == [
               {:declaration, :inner, {:struct, [{:declaration, :a, :int}]}},
               {:declaration, :tag, {:enum, [A: 0]}}
             ]
    end

    test "tells a keyword from an identifier that starts with one" do
      source = """
      struct s {
          internal a;
          int interface;
          stringy b;
          voided c;
      };
      """

      assert [{:struct, :s, declarations}] = parse!(source)

      assert declarations == [
               {:declaration, :a, {:named, :internal}},
               {:declaration, :interface, :int},
               {:declaration, :b, {:named, :stringy}},
               {:declaration, :c, {:named, :voided}}
             ]
    end
  end

  describe "unions" do
    test "reads the discriminant, the arms and the default" do
      source = """
      union u switch (int type) {
      case 0:
          int i;
      case 1:
      case 2:
          string s<16>;
      default:
          void;
      };
      """

      assert parse!(source) == [
               {:union, :u,
                {:switch, {:declaration, :type, :int},
                 [
                   {[0], {:declaration, :i, :int}},
                   {[1, 2], {:declaration, :s, {:string, 16}}}
                 ], {:default, :void}}}
             ]
    end

    test "reads a union without a default" do
      source = """
      union u switch (bool present) {
      case TRUE:
          int i;
      };
      """

      assert parse!(source) == [
               {:union, :u,
                {:switch, {:declaration, :present, :bool},
                 [{[{:identifier, :TRUE}], {:declaration, :i, :int}}], :none}}
             ]
    end
  end

  describe "typedefs" do
    test "reads a typedef of each shape" do
      source = """
      typedef string name<64>;
      typedef name *maybe_name;
      typedef opaque uuid[16];
      typedef int count;
      """

      assert parse!(source) == [
               {:typedef, {:declaration, :name, {:string, 64}}},
               {:typedef, {:declaration, :maybe_name, {:optional, {:named, :name}}}},
               {:typedef, {:declaration, :uuid, {:opaque, {:fixed, 16}}}},
               {:typedef, {:declaration, :count, :int}}
             ]
    end
  end

  describe "source text" do
    test "reads an empty description" do
      assert parse!("") == []
      assert parse!("\n\n") == []
    end

    test "skips comments" do
      source = """
      /* a leading comment */
      const A = 1; /* a trailing one */
      /*
       * One that spans lines, with a * inside it.
       */
      const B = 2;
      """

      assert parse!(source) == [{:const, :A, 1}, {:const, :B, 2}]
    end

    test "skips the lines rpcgen passes to C" do
      source = """
      %#include <libvirt/libvirt.h>
      %#define IN_LIBVIRT
      const A = 1;
      """

      assert parse!(source) == [{:const, :A, 1}]
    end

    test "names what it wanted where a value belongs" do
      assert DataDescription.parse("const A = 1;\n\nconst B = ?;\n") ==
               {:error, {3, "expected a name while processing a value"}}
    end

    test "names what it wanted where a name belongs" do
      assert DataDescription.parse("const A = 1;\nconst = 2;\n") ==
               {:error, {2, "expected a name"}}
    end

    test "names the punctuation a declaration is missing" do
      assert DataDescription.parse("struct s { int a }\n") == {:error, {1, "expected ';'"}}
      assert DataDescription.parse("struct s int a; };\n") == {:error, {1, "expected '{'"}}
      assert DataDescription.parse("enum e { A = 0\n") == {:error, {2, "expected '}'"}}
    end

    test "reports a definition it does not recognise" do
      assert DataDescription.parse("const A = 1;\nnonsense\n") ==
               {:error, {2, "expected a definition"}}
    end
  end

  describe "parse_file/1" do
    @tag :tmp_dir
    test "reads a description from disk", %{tmp_dir: tmp_dir} do
      path = Path.join(tmp_dir, "example.x")
      File.write!(path, "const A = 1;")

      assert DataDescription.parse_file(path) == {:ok, [{:const, :A, 1}]}
    end

    test "passes on the reason a file cannot be read" do
      assert DataDescription.parse_file("does/not/exist.x") == {:error, :enoent}
    end
  end
end

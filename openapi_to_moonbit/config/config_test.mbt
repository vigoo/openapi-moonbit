// Tests for `openapi_to_moonbit/config`.

///|
test "GeneratorConfig::from_yaml parses full config and presets" {
  let yaml =
    #|module: vigoo/petstore_client
    #|version: 0.2.0
    #|description: Petstore API client
    #|client_name: PetstoreClient
    #|error_name: PetstoreError
    #|enum_policy: open
    #|open_unions: true
    #|tri_state: true
    #|format_overrides:
    #|  date-time: String
    #|  uuid: String
    #|ignored_paths:
    #|  - /internal/debug
    #|  - /admin/*
    #|global_tags:
    #|  - Common
    #|type_renames:
    #|  PetDTO: Pet
    #|operation_renames:
    #|  listPets: get_all_pets
    #|license_header:
    #|  - Copyright 2026 Example Inc.
    #|model_split_threshold: 25
  let cfg = @config.GeneratorConfig::from_yaml(yaml)
  assert_eq(cfg.module_name, "vigoo/petstore_client")
  assert_eq(cfg.module_version, "0.2.0")
  assert_eq(cfg.client_name, "PetstoreClient")
  assert_eq(cfg.error_name, "PetstoreError")
  assert_eq(cfg.open_string_enums, true)
  assert_eq(cfg.open_tagged_unions, true)
  assert_eq(cfg.tri_state, true)
  assert_eq(cfg.format_override("date-time"), Some("String"))
  assert_eq(cfg.is_path_ignored("/internal/debug"), true)
  assert_eq(cfg.is_path_ignored("/admin/users"), true)
  assert_eq(cfg.is_path_ignored("/pets"), false)
  assert_eq(cfg.resolve_type_name("PetDTO"), "Pet")
  assert_eq(cfg.resolve_type_name("Owner"), "Owner")
  assert_eq(cfg.resolve_operation_name("listPets", "list_pets"), "get_all_pets")
  assert_eq(cfg.model_split_threshold, 25)
  let ir_opts = cfg.to_ir_options()
  assert_eq(ir_opts.open_string_enums, true)
  assert_eq(ir_opts.open_tagged_unions, true)
  assert_eq(ir_opts.global_tags, ["Common"])
}

///|
test "GeneratorConfig::from_yaml rejects unknown keys and bad types" {
  let bad_key = Ok(@config.GeneratorConfig::from_yaml("bogus_key: true")) catch {
    @config.InvalidField(field~, ..) => Err(field)
    _ => Err("other")
  }
  assert_eq(bad_key, Err("bogus_key"))
  let bad_policy = Ok(@config.GeneratorConfig::from_yaml("enum_policy: maybe")) catch {
    @config.InvalidField(field~, ..) => Err(field)
    _ => Err("other")
  }
  assert_eq(bad_policy, Err("enum_policy"))
  let neg_split = Ok(
    @config.GeneratorConfig::from_yaml("model_split_threshold: -1"),
  ) catch {
    @config.InvalidField(field~, ..) => Err(field)
    _ => Err("other")
  }
  assert_eq(neg_split, Err("model_split_threshold"))
  let colliding_names = Ok(
    @config.GeneratorConfig::from_yaml(
      "client_name: SameName\nerror_name: SameName",
    ),
  ) catch {
    @config.InvalidField(field~, ..) => Err(field)
    _ => Err("other")
  }
  assert_eq(colliding_names, Err("error_name"))
  let null_opt = @config.GeneratorConfig::from_yaml(
    "description: null\nrepository: null",
  )
  assert_eq(null_opt.description, None)
  assert_eq(null_opt.repository, None)
}

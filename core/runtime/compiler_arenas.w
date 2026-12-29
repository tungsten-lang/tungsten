# Exact-width AST slab store (@g_ast_store), body arena, sparse/span/sidecar
# tables, AST string interning, packed WIRE instruction & sequence arena
# (@g_wire_arena), source-location file tables, packed tokens, and TWCORE1
# (.twc) compiler graph snapshot serializer/deserializer.

+ WWireArenaView
  - data (raw)
    u64 base
    u32 cursor
    u32 cap
    u32 generation

+ WWireOvfNodeView
  - data (raw)
    u32 off
    u32 next_idx
    u64 sym
    u64 val

+ WAstSparseRecView
  - data (raw)
    i64 sym
    u32 next_idx
    u32 _pad
    u64 val

+ WAstLayoutValView
  - data (raw)
    u64 ivar_offsets
    u64 ivar_count
    u8  present
    u8[7] _pad

+ WAstBodyBuilderView
  - data (raw)
    u64 items
    u32 size
    u32 cap
    u32 next_free
    u8  active
    u8[3] _pad

+ WAstSpanPairView
  - data (raw)
    u64 loc
    u64 loc_end

+ WLocFileEntryView
  - data (raw)
    u64 path
    u64 line_at
    u64 col_at
    u32 len
    u32 path_len

+ WAstLinFrameView
  - data (raw)
    u32 kind
    u32 dst_off
    u32 idx
    u32 len
    u64 ptr

+ WAstLinMapView
  - data (raw)
    u64 keys
    u64 vals
    u32 cap
    u32 count

+ WCoreGraphSeenView
  - data (raw)
    u64 identity
    u32 id
    u8  kind
    u8  used
    u16 _pad

+ WCoreGraphWriterView
  - data (raw)
    u64 data
    u64 size
    u64 cap
    i32 failed
    i32 in_ast_slab
    u64 seen
    u64 seen_cap
    u64 seen_count

+ WCoreGraphTextSlotView
  - data (raw)
    u64 bytes
    u32 len
    u32 _pad
    u64 hash
    u64 val

+ WCoreGraphReaderView
  - data (raw)
    u64 data
    u64 size
    u64 off
    i32 failed
    i32 loc_old_file_id
    i32 loc_new_file_id
    u32 _pad
    u64 refs
    u64 ref_count
    u64 ref_cap
    u64 sym_cache
    u64 str_cache

+ WCompilerArenasState
  - data (raw)
    i32      ast_ready
    i32      wire_ready
    u8[152]  ast_width
    u8[152]  ast_storage
    u8[152]  ast_mask
    u8[152]  ast_fc
    u64[152] ast_kind_sym
    u64[912] ast_field_sym
    u64      ast_node_key_sym
    u64      ast_empty_children
    u64[276] wire_meta
    u16[276] wire_subst_seq_mask
    u64[4416] wire_schema_syms
    u64[4096] wire_field_cache
    u32[1024] wire_ovf_buckets
    u64      wire_ovf_nodes
    u32      wire_ovf_count
    u32      wire_ovf_cap
    u64      temp_operands_arr
    u64      sparse_sym_bloom
    u64[64]  sparse_pair_bloom
    u64[64]  typed_sparse_sym
    u8[64]   typed_sparse_kind
    u64      loc_files
    u32      loc_file_count
    u32      loc_file_cap
    u64      core_cache_seq

fn __arenas_state_init_slow(slot_addr) (i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  p = calloc(1, 86016) ## i64
  ptr_store_u64(slot_addr, p ## u64)
  p

fn __arenas_state() i64
  Tungsten.alwaysinline!
  slot = __ll_arena_state_slot_addr(0)
  p = ptr_load_u64(slot) ## i64
  if p != 0
    return p
  __arenas_state_init_slow(slot)

fn __unbox_or_raw_i64(v) (i64) i64
  Tungsten.alwaysinline!
  __wv_is_int?(v) ? __wv_as_int(v) : v

fn __sym_canonical_fast(sym) (i64) i64
  Tungsten.alwaysinline!
  u = sym ## u64
  if ((u >> 1) & 7) == 6
    return ((u & 0xFFFF_FFFC_0FFF_FFFF) | 1) ## i64
  sym

fn __make_canon_sym_n(p, len) (i64, i64) i64
  if len <= 5
    return (__box_sso_ptr(p, len) | 1)
  if len <= 253
    s = __slab_intern_insert(p, len, w_rt_bytes_ascii_p(p, len), 1)
    su = s ## u64
    if ((su >> 1) & 7) == 6
      return ((su & 0xFFFF_FFFC_0FFF_FFFF) | 1) ## i64
    return (su | 1) ## i64
  (w_rt_string_n_known_ascii(p, len, 1) | 1)

fn __arr_new_inline_w64(n) (i64) i64
  Tungsten.inline!
  cnt = n < 0 ? 0 : n
  ap = malloc(24 + (cnt << 3)) ## i64
  am = WArrayMetaView.at(ap)
  am$flags = 66
  am$ebits = 65
  am$encoding_id = 0
  am$gc_flags = 0
  am$start = 0
  am$size = cnt ## i32
  am$cap = cnt ## i32
  am$slots = (ap + 24) ## u64
  __rt_gc_notify(2, ap, 24 + (cnt << 3))
  (0xFFF4_0000_0000_0000 | (ap ## u64)) ## i64

fn __sparse_hash_u64(k) (u64) u64
  Tungsten.alwaysinline!
  x = k ^ (k >> 33)
  x *= 0xFF51_AFD7_ED55_8CCD
  x ^= x >> 33
  x *= 0xC4CE_B9FE_1A85_EC53
  x ^ (x >> 33)

# ---- Compact Schema Table Loaders ----

fn __parse_spec_u32(p, pos_ptr, end_pos) (i64, i64, i64) u64
  cur = ptr_load_u64(pos_ptr) ## i64
  acc = 0 ## u64
  while cur < end_pos
    b = raw_load_u8(p, cur) ## i64
    if b == 44 || b == 59
      ptr_store_u64(pos_ptr, (cur + 1) ## u64)
      return acc
    acc = acc * 10 + ((b - 48) ## u64)
    cur += 1
  ptr_store_u64(pos_ptr, cur ## u64)
  acc

fn __parse_spec_sym(p, pos_ptr, end_pos, sep_out_ptr) (i64, i64, i64, i64) i64
  cur = ptr_load_u64(pos_ptr) ## i64
  start = cur
  while cur < end_pos
    b = raw_load_u8(p, cur) ## i64
    if b == 44 || b == 59
      ptr_store_u64(pos_ptr, (cur + 1) ## u64)
      ptr_store_u64(sep_out_ptr, b ## u64)
      return __make_canon_sym_n(p + start, cur - start)
    cur += 1
  ptr_store_u64(pos_ptr, cur ## u64)
  ptr_store_u64(sep_out_ptr, 59)
  __make_canon_sym_n(p + start, cur - start)

fn __ensure_ast_schemas_slow(st_addr) (i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  st = WCompilerArenasState.at(st_addr)
  if st$ast_ready != 0
    return 0
  spec_s = "1,0,3,0,1,char,value;2,0,3,0,1,codepoint,value;3,0,3,0,1,color,rgba;4,0,3,0,1,lambda_arity,value;5,0,3,0,1,parg,index;6,0,3,0,1,regex_capture,index;7,0,3,0,1,superscript,value;15,0,5,0,0,nil_lit;16,0,5,0,0,self_ref;17,0,5,0,0,view_base;18,0,5,0,0,view_value;19,0,5,0,0,return;20,0,6,0,1,int,value;21,0,7,0,2,int,value,raw;22,0,4,0,1,var,name;23,0,4,0,1,ivar,name;24,0,4,0,1,cvar,name;25,0,4,0,1,gvar,name;26,0,4,0,1,symbol,value;27,0,4,0,1,string,value;28,0,4,0,1,class_ref,name;29,0,5,0,0,break;30,0,5,0,0,next;33,2,1,3,2,and,left,right;34,1,1,1,1,array,elements;35,3,1,7,3,assign,target,value,type_hint;36,4,1,15,4,begin,body,rescue_var,rescue_body,ensure_body;37,3,1,5,3,binary_op,left,op,right;38,2,1,3,2,block,params,body;39,1,2,0,1,bool,value;41,1,1,1,1,byte_array,values;42,1,1,1,1,byte_array_interp,parts;43,4,1,13,4,call,receiver,name,args,block;44,2,1,3,2,case,whens,else_body;45,3,1,7,3,case_arm,pattern,guard,body;46,3,1,7,3,case_value,subject,arms,else_body;48,1,1,0,1,cidr4,value;49,4,1,4,4,class_def,name,superclass,body,class_role;52,3,1,5,3,compound_assign,target,op,value;53,3,1,0,3,currency,amount,prefix,suffix;55,1,1,0,1,date,value;56,1,1,0,1,datetime,value;57,1,1,0,1,decimal,value;58,1,1,0,1,duration,raw;59,2,1,0,2,encoded,value,encoding;60,3,1,0,3,extern_fn,name,return_type,param_types;61,2,1,3,2,extern_lib,lib_name,declarations;62,2,1,2,2,field_decl,name,field_type;63,1,1,0,1,float,value;64,4,1,14,4,fn_def,name,params,body,type_hints;65,1,1,1,1,go,body;66,5,1,30,5,gpu_kernel_def,name,params,body,attribute,type_hints;67,1,1,1,1,hash_literal,entries;68,4,1,15,4,if,condition,then_body,elsif_clauses,else_body;69,2,1,3,2,in_test,lhs,elements;70,3,1,0,3,int,value,format,raw;71,1,1,0,1,ip4,value;73,1,1,0,1,key,value;75,3,1,4,3,layout_def,kernel,variant,directives;76,1,1,0,1,magic_constant,name;77,1,1,0,1,map_op,name;78,5,1,14,5,method_def,name,params,body,type_hints,is_class_method;79,2,1,2,2,module_def,name,body;80,1,1,0,1,month,value;81,2,1,3,2,multi_assign,targets,value;84,1,1,1,1,not,operand;85,3,1,7,3,on_guard,predicate,capabilities,body;86,2,1,3,2,or,left,right;87,2,1,3,2,parallel_with,bindings,body;88,6,1,2,6,param,name,default,ivar_assign,keyword,block_param,splat;90,2,1,3,2,passthrough,expression,value;91,1,1,1,1,print,value;92,1,1,1,1,program,expressions;93,1,1,1,1,puts,value;94,2,1,0,2,quantity,number_str,unit;95,1,1,1,1,raise,value;96,3,1,3,3,range,from,to,exclusive;97,1,1,0,1,rational,value;98,2,1,0,2,regex,pattern,options;100,2,1,3,2,rescue_expr,body,fallback;101,1,1,1,1,return,value;102,4,1,13,4,safe_nav,receiver,name,args,block;103,3,1,4,3,schedule_def,kernel,variant,directives;106,1,1,1,1,string_interp,parts;107,1,1,1,1,super,args;110,1,1,1,1,symbol_array,symbols;111,2,1,3,2,target_and,left,right;112,1,1,0,1,target_designator,name;113,1,1,1,1,target_not,expression;114,2,1,3,2,target_or,left,right;115,1,1,0,1,time,value;116,2,1,2,2,trait_def,name,body;117,1,1,0,1,trait_include,name;118,2,1,2,2,typed_array,element_type,size;119,2,1,2,2,typed_array_new,element_type,size;120,2,1,2,2,unary_op,op,operand;121,1,1,0,1,use,path;122,1,1,0,1,uuid,value;124,2,1,1,2,view_access,view_name,index;126,3,1,0,3,view_decl,name,kind,count;127,1,1,0,1,view_field,field;129,2,1,3,2,when,conditions,body;130,2,1,3,2,while,condition,body;131,2,1,3,2,with,bindings,body;132,1,1,1,1,word_array,words;133,2,1,0,2,wvalue,value,raw;134,1,1,1,1,yield,args;135,2,1,3,2,cidr_match,subject,cidr;136,2,1,3,2,regex_match,regex,subject;137,1,1,0,1,namespace_decl,namespace;138,1,1,1,1,ivars_decl,entries;139,3,1,4,3,file,path,source,body;140,3,1,3,3,map,source,func,kind;141,3,1,2,3,calc,op,source,type_intent;143,1,1,1,1,recase,value;144,1,1,1,1,next,value;145,2,1,1,2,view_field_var,receiver,field;146,1,1,0,1,ip6,value;147,1,1,0,1,cidr6,value;148,2,1,1,2,type_ascription,expression,type_hint;"
  scratch = stack_alloc(32)
  len = __str_bytes_view(wvalue_bits(spec_s) ## i64, scratch + 16)
  p = ptr_load_u64(scratch + 16) ## i64
  pos_p = scratch
  sep_p = scratch + 8
  ptr_store_u64(pos_p, 0)
  st$ast_node_key_sym = wvalue_bits(:node) ## u64
  st$ast_empty_children = __arr_new_inline_w64(0) ## u64
  while (ptr_load_u64(pos_p) ## i64) < len
    k = __parse_spec_u32(p, pos_p, len) ## i64
    w = __parse_spec_u32(p, pos_p, len) ## u8
    sc_st = __parse_spec_u32(p, pos_p, len) ## u8
    mk = __parse_spec_u32(p, pos_p, len) ## u8
    fc = __parse_spec_u32(p, pos_p, len) ## u8
    ksym = __parse_spec_sym(p, pos_p, len, sep_p)
    st$ast_width[k] = w
    st$ast_storage[k] = sc_st
    st$ast_mask[k] = mk
    st$ast_fc[k] = fc
    st$ast_kind_sym[k] = ksym ## u64
    fi = 0 ## i64
    while fi < (fc ## i64) && (ptr_load_u64(sep_p) ## i64) == 44
      fsym = __parse_spec_sym(p, pos_p, len, sep_p)
      st$ast_field_sym[k * 6 + fi] = fsym ## u64
      fi += 1
  st$ast_ready = 1
  0

fn __ensure_ast_schemas(st_addr) (i64) i64
  Tungsten.alwaysinline!
  if WCompilerArenasState.at(st_addr)$ast_ready == 0
    __ensure_ast_schemas_slow(st_addr)
  st_addr

fn __ensure_wire_schemas_slow(st_addr) (i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  st = WCompilerArenasState.at(st_addr)
  if st$wire_ready != 0
    return 0
  spec_s = "1,3,0,2,1,0,3,0,lhs,rhs,temp;2,3,0,2,1,0,3,0,lhs,rhs,temp;3,2,0,255,1,0,2,0,count,ptr;4,1,0,255,1,0,1,0,ptr;5,3,0,2,1,0,3,0,lhs,rhs,temp;6,3,0,2,1,0,3,0,lhs,rhs,temp;7,0,0,255,1,0,0,0;8,2,0,1,1,0,1,0,arr,temp;9,4,0,3,1,4,3,4,arr,idx,s,temp;10,2,0,0,1,0,2,0,temp,value;11,5,0,4,1,0,15,0,ap,bp,n,outp,temp;12,8,0,7,1,0,127,0,aoff,ap,boff,bp,n,ooff,outp,temp;13,3,0,2,1,0,3,0,lhs,rhs,temp;14,7,0,6,1,0,63,0,aoff,ap,bsc,n,ooff,outp,temp;15,5,0,2,1,0,27,0,hq,nb,temp,twp,vp;16,6,0,3,1,0,55,0,hq,ivp,nb,temp,twp,vp;17,9,0,8,1,0,255,0,aoff,ap,boff,bp,na,nb,ooff,outp,temp;18,5,0,4,1,0,15,0,ap,bp,n,outp,temp;19,5,0,2,1,0,27,0,hq,nb,temp,twp,vp;20,5,0,4,1,0,15,0,ap,bp,n,outp,temp;21,5,0,4,1,0,15,0,ap,bp,n,outp,temp;22,8,0,7,1,0,127,0,aoff,ap,boff,bp,n,ooff,outp,temp;23,7,2,6,1,16,5,16,arr,bits,idx,idx_raw,s,signed,temp;24,5,0,3,1,0,0,0,byte_len,slot_id,string_id,temp,temp_ptr;25,2,0,0,1,0,2,0,temp,value;26,2,0,0,1,0,2,0,temp,value;27,2,0,0,1,0,2,0,temp,value;28,2,0,0,1,0,2,0,temp,value;29,2,0,0,1,0,2,0,temp,value;30,2,0,0,1,0,2,0,temp,value;31,4,0,3,1,0,5,0,arr,as_i1,idx,temp;32,4,0,2,1,0,11,0,arr,idx,temp,val;33,3,0,255,1,0,0,0,label,novec,unroll_count;34,3,0,255,1,0,0,0,class_name,name_byte_len,name_str_id;35,8,2,7,1,3,0,2,arg_types,args,call_conv,loc_site_id,name,src_col,src_line,temp;36,3,2,2,1,0,1,0,arg,name,temp;37,3,2,2,1,1,0,1,args,name,temp;38,2,2,255,1,1,0,1,args,name;39,2,2,255,1,0,1,0,arg,name;40,4,0,3,1,0,2,0,bits,cap,slot,temp;41,5,0,3,1,0,21,0,lhs,name,rhs,temp,value;42,5,0,255,1,0,0,0,col,file_byte_len,file_str_id,line,temp_ptr;43,14,4,12,1,1,192,1,args,construct_class,construct_fn,devirt_class,devirt_fn,ic_id,method_name_val,receiver,scalar_source_argc1,scalar_source_argc2,src_col,src_line,temp,temp_args_val;44,2,0,0,1,0,2,0,temp,value;45,1,0,0,1,0,0,0,temp;46,1,0,0,1,0,0,0,temp;47,2,0,1,1,0,1,0,cap,temp;48,3,0,2,1,0,2,0,bits,cap,temp;49,2,0,1,1,0,0,0,slot,temp;50,2,0,1,1,0,0,0,slot,temp;51,2,0,1,1,0,0,0,slot,temp;52,3,0,2,1,0,1,0,cap,slot,temp;53,4,0,3,1,0,2,0,bits,cap,slot,temp;54,3,0,255,1,0,1,0,class_temp,ivar_byte_len,ivar_str_id;55,7,0,255,1,0,2,0,arity,class_temp,fn_name,method_byte_len,method_str_id,min_arity,splat_index;56,7,0,255,1,0,2,0,arity,class_temp,fn_name,method_byte_len,method_str_id,min_arity,splat_index;57,4,0,3,1,0,4,0,name_byte_len,name_str_id,super_reg,temp;58,2,0,255,1,0,2,0,class_name,value;59,0,0,255,1,0,0,0;60,5,0,4,1,0,4,0,block_arity,capture_count,captures_ptr,fn_name,temp;61,4,0,255,1,0,1,0,cond,else_label,prof,then_label;62,2,0,1,1,0,0,0,codepoint,temp;63,5,0,4,1,0,0,0,a,b,g,r,temp;64,4,0,3,1,0,0,0,scale,sig,symbol_id,temp;65,8,0,5,1,0,0,0,day,hour,min,month,sec,temp,tz,year;66,3,0,2,1,0,0,0,scale,sig,temp;67,3,0,2,1,0,0,0,months,ms,temp;68,2,0,1,1,0,0,0,ns,temp;69,6,0,5,1,0,0,0,a,b,c,cidr,d,temp;70,5,0,3,1,0,0,0,byte_len,cidr,string_id,temp,temp_ptr;71,4,0,2,1,0,0,0,scale,sig,temp,unit_id;72,3,0,2,1,0,0,0,den,num,temp;73,4,0,2,1,0,0,0,byte_len,string_id,temp,temp_ptr;74,4,0,3,1,0,5,0,lhs,pred,rhs,temp;75,4,0,2,1,0,11,0,lhs,rhs,temp,value;76,4,0,2,1,0,11,0,lhs,rhs,temp,value;77,2,0,1,1,0,0,0,name,temp;78,2,0,0,1,0,2,0,temp,value;79,2,0,0,1,0,2,0,temp,value;80,2,0,0,1,0,2,0,temp,value;81,2,0,0,1,0,2,0,temp,value;82,2,0,0,1,0,2,0,temp,value;83,2,0,0,1,0,2,0,temp,value;84,1,0,255,1,0,1,0,value;85,4,0,3,1,0,5,0,base,count,index,temp;86,2,0,0,1,0,2,0,temp,value;87,3,0,2,1,0,3,0,lhs,rhs,temp;88,4,0,3,1,0,5,0,lhs,pred,rhs,temp;89,3,0,2,1,0,3,0,lhs,rhs,temp;90,2,0,0,1,0,2,0,temp,value;91,2,0,0,1,0,2,0,temp,value;92,5,0,3,1,0,2,0,byte_len,self_reg,str_id,temp,temp_ptr;93,3,0,2,1,0,2,0,offset,self_reg,temp;94,6,0,3,1,0,34,0,byte_len,self_reg,str_id,temp,temp_ptr,value;95,4,0,2,1,0,10,0,offset,self_reg,temp,value;96,2,0,1,1,0,0,0,class_name,temp;97,2,0,1,1,0,0,0,cvar_key,temp;98,3,0,1,1,0,0,0,name,temp,type;99,2,0,1,1,0,1,0,ptr,temp;100,3,0,2,1,0,3,0,index,ptr,temp;101,2,0,1,1,0,0,0,global,temp;102,2,0,1,1,0,1,0,ptr,temp;103,3,0,2,1,0,3,0,index,ptr,temp;104,3,0,2,1,0,3,0,index,ptr,temp;105,3,0,2,1,0,3,0,index,ptr,temp;106,3,0,1,1,0,4,0,shift,temp,value;107,3,0,2,1,0,3,0,lhs,rhs,temp;108,3,0,2,1,0,2,0,fn_name,table,temp;109,4,0,3,1,1,4,1,args,fn_name,table,temp;110,4,0,3,1,1,4,1,args,fn_name,table,temp;111,1,0,0,1,0,0,0,temp;112,3,0,2,1,0,3,0,lhs,rhs,temp;113,3,0,2,1,0,3,0,lhs,rhs,temp;114,2,0,0,1,0,2,0,temp,value;115,3,0,1,1,0,1,0,raw,temp,temp_bits;116,3,0,1,1,0,1,0,raw,temp,temp_masked;117,3,0,1,1,0,1,0,boxed,temp,temp_bits;118,3,0,1,1,0,1,0,boxed,temp,temp_shl;119,2,0,255,1,0,1,0,class_temp,kind_id;120,2,0,0,1,0,2,0,temp,value;121,1,0,0,1,0,0,0,temp;122,3,0,2,1,0,3,0,lhs,rhs,temp;123,5,2,4,1,0,10,0,a_label,a_value,b_label,b_value,temp;124,2,2,1,1,1,0,1,incoming,temp;125,2,0,0,1,0,2,0,temp,value;126,2,0,0,1,0,2,0,temp,value;127,4,0,3,1,0,3,0,index,ptr,slot_type,temp;128,2,0,0,1,0,2,0,temp,value;129,2,0,0,1,0,2,0,temp,value;130,3,0,255,1,0,0,0,byte_len,str_id,unit_id;131,1,2,255,1,0,1,0,value;132,2,2,255,1,0,2,0,function_recycle_count,value;133,0,2,255,1,0,0,0;134,3,0,2,1,0,3,0,lhs,rhs,temp;135,1,0,255,1,0,0,0,id;136,1,0,255,1,0,0,0,id;137,3,0,2,1,0,3,0,lhs,rhs,temp;138,4,0,2,1,0,11,0,cond,else_val,temp,then_val;139,2,0,1,1,0,1,0,buf,temp;140,3,0,2,1,0,3,0,lhs,rhs,temp;141,4,0,3,1,1,0,1,fields,kind,sc,temp;142,2,0,255,1,0,0,0,temp_ptr,total_bytes;143,2,0,1,1,0,0,0,const_name,temp;144,8,2,7,1,32,9,32,arr,bits,headerless,idx,idx_raw,s,signed,temp;145,9,2,7,1,32,265,32,arr,bits,headerless,idx,idx_raw,s,signed,temp,value;146,2,0,255,1,0,2,0,cvar_key,value;147,2,0,255,1,0,3,0,ptr,value;148,2,0,255,1,0,3,0,ptr,value;149,3,0,255,1,0,4,0,name,type,value;150,2,0,255,1,0,3,0,ptr,value;151,2,0,255,1,0,2,0,global,value;152,2,0,255,1,0,3,0,dest,value;153,4,0,2,1,0,11,0,index,ptr,temp,value;154,4,0,2,1,0,0,0,byte_len,string_id,temp,temp_ptr;155,3,0,2,1,0,3,0,lhs,rhs,temp;156,3,0,2,1,0,3,0,lhs,rhs,temp;157,4,0,255,1,1,8,0,cases,default_label,is_symbol,value;158,4,0,2,1,0,0,0,byte_len,string_id,temp,temp_ptr;159,2,0,0,1,0,2,0,temp,value;160,2,0,0,1,0,2,0,temp,value;161,2,0,0,1,0,2,0,temp,value;162,2,0,0,1,0,2,0,temp,value;163,2,0,0,1,0,2,0,temp,value;164,2,0,0,1,0,2,0,temp,value;165,2,0,0,1,0,2,0,temp,value;166,2,0,255,1,0,1,0,class_temp,dispatch_key;167,9,2,7,1,32,265,32,arr,bits,compound_op,idx,idx_raw,s,signed,temp,value;168,7,2,6,1,16,5,16,arr,bits,idx,idx_raw,s,signed,temp;169,8,2,6,1,16,133,16,arr,bits,idx,idx_raw,s,signed,temp,value;170,0,0,255,1,0,0,0;171,2,0,0,1,0,2,0,temp,value;172,3,0,2,1,0,3,0,index,ptr,temp;173,3,0,2,1,0,3,0,index,ptr,temp;174,5,0,4,1,0,4,0,field_type,offset,ptr,size,temp;175,4,0,3,1,0,5,0,index,offset,ptr,temp;176,6,0,5,1,0,10,0,elem,index,offset,ptr,size,temp;177,6,0,4,1,0,36,0,field_type,offset,ptr,size,temp,value;178,7,0,5,1,0,74,0,elem,index,offset,ptr,size,temp,value;179,3,0,2,1,0,3,0,lhs,rhs,temp;180,2,0,0,1,0,2,0,temp,value;181,2,0,0,1,0,2,0,temp,value;182,2,0,0,1,0,2,0,temp,value;191,3,0,2,1,0,3,0,lhs,rhs,temp;193,6,0,4,1,0,6,0,block_id,lhs,rhs,rt_fallback,temp,trap;195,3,0,2,1,0,3,0,lhs,rhs,temp;196,3,0,2,1,0,3,0,lhs,rhs,temp;197,3,0,2,1,0,3,0,lhs,rhs,temp;198,7,0,6,1,0,59,0,ap,bp,entry_label,na,nb,outp,temp;199,5,0,4,1,0,15,0,ap,bp,n,outp,temp;200,5,0,4,1,0,15,0,ap,bp,n,outp,temp;201,5,0,4,1,0,15,0,ap,bp,n,outp,temp;202,7,0,6,1,0,59,0,ap,bp,entry_label,na,nb,outp,temp;205,5,2,4,1,3,0,2,arg_types,args,call_conv,name,temp;206,1,0,255,1,0,1,0,value;207,1,0,255,1,0,1,0,value;208,1,0,255,1,0,1,0,value;209,1,0,255,1,0,1,0,value;210,1,0,255,1,0,1,0,value;211,1,0,255,1,0,1,0,value;212,1,0,255,1,0,1,0,value;213,1,0,255,1,0,1,0,value;215,4,0,3,1,0,6,0,fp_flags,lhs,rhs,temp;216,4,0,3,1,0,6,0,fp_flags,lhs,rhs,temp;217,4,0,3,1,0,6,0,fp_flags,lhs,rhs,temp;218,2,0,0,1,0,2,0,temp,value;219,2,0,0,1,0,2,0,temp,value;220,2,0,0,1,0,2,0,temp,value;221,4,0,3,1,0,6,0,fp_flags,lhs,rhs,temp;222,4,0,3,1,0,6,0,fp_flags,lhs,rhs,temp;223,4,0,3,1,0,5,0,lhs,pred,rhs,temp;224,2,0,1,1,0,1,0,ptr,temp;226,3,0,2,1,0,3,0,index,ptr,temp;227,2,0,1,1,0,1,0,ptr,temp;228,2,0,1,1,0,1,0,ptr,temp;231,6,0,4,1,0,6,0,block_id,lhs,rhs,rt_fallback,temp,trap;232,3,0,2,1,0,3,0,lhs,rhs,temp;234,3,0,2,1,0,3,0,lhs,rhs,temp;235,3,0,2,1,0,3,0,lhs,rhs,temp;237,3,0,2,1,0,3,0,lhs,rhs,temp;238,2,0,0,1,0,2,0,temp,value;239,3,0,2,1,0,3,0,lhs,rhs,temp;240,2,0,0,1,0,2,0,temp,value;241,2,0,0,1,0,2,0,temp,value;244,3,0,2,1,0,3,0,lhs,rhs,temp;245,3,0,2,1,0,3,0,lhs,rhs,temp;248,2,0,255,1,0,3,0,ptr,value;250,3,0,2,1,0,3,0,lhs,rhs,temp;252,6,0,4,1,0,6,0,block_id,lhs,rhs,rt_fallback,temp,trap;254,2,0,0,1,0,2,0,temp,value;256,3,0,2,1,0,3,0,lhs,rhs,temp;257,3,0,2,1,0,3,0,lhs,rhs,temp;258,2,0,0,1,0,2,0,temp,value;259,2,0,0,1,0,2,0,temp,value;260,3,0,2,1,0,3,0,lhs,rhs,temp;261,3,0,2,1,0,3,0,lhs,rhs,temp;262,3,0,2,1,0,3,0,lhs,rhs,temp;268,2,0,255,1,0,0,0,type,value;269,2,0,0,1,0,2,0,temp,value;270,2,0,0,1,0,2,0,temp,value;271,3,0,2,1,0,3,0,arr,index,temp;272,4,0,2,1,0,11,0,arr,index,temp,value;273,3,0,2,1,0,3,0,arr,index,temp;274,1,0,255,1,0,1,0,value;"
  scratch = stack_alloc(32)
  len = __str_bytes_view(wvalue_bits(spec_s) ## i64, scratch + 16)
  p = ptr_load_u64(scratch + 16) ## i64
  pos_p = scratch
  sep_p = scratch + 8
  ptr_store_u64(pos_p, 0)
  while (ptr_load_u64(pos_p) ## i64) < len
    k = __parse_spec_u32(p, pos_p, len) ## i64
    fc = __parse_spec_u32(p, pos_p, len)
    ec = __parse_spec_u32(p, pos_p, len)
    ts = __parse_spec_u32(p, pos_p, len)
    isc = __parse_spec_u32(p, pos_p, len)
    seqm = __parse_spec_u32(p, pos_p, len)
    scalm = __parse_spec_u32(p, pos_p, len)
    sseqm = __parse_spec_u32(p, pos_p, len)
    meta = (fc & 0xFF) | ((ec & 0xFF) << 8) | ((ts & 0xFF) << 16) | ((isc & 0xFF) << 24) | ((seqm & 0xFFFF) << 32) | ((scalm & 0xFFFF) << 48)
    st$wire_meta[k] = meta
    st$wire_subst_seq_mask[k] = sseqm ## u16
    if fc > 0
      # Re-check separator byte before first field name
      fi = 0 ## i64
      while fi < (fc ## i64)
        fsym = __parse_spec_sym(p, pos_p, len, sep_p)
        st$wire_schema_syms[k * 16 + fi] = fsym ## u64
        fi += 1
  st$wire_ready = 1
  0

fn __ensure_wire_schemas(st_addr) (i64) i64
  Tungsten.alwaysinline!
  if WCompilerArenasState.at(st_addr)$wire_ready == 0
    __ensure_wire_schemas_slow(st_addr)
  st_addr

# ---- Packed Tokens & Source Locations ----

fn w_make_token_extern(tok_type, length, offset) (i64, i64, i64) i64
  Tungsten.export!("w_make_token_extern")
  Tungsten.alwaysinline!
  (0xFFFC_0000_0000_0000 | (((tok_type ## u64) & 0xFF) << 38) | (((length ## u64) & 0xFFF) << 26) | (((offset ## u64) & 0xFFFFFF) << 2)) ## i64

fn w_token_type_extern(v) (i64) i64
  Tungsten.export!("w_token_type_extern")
  Tungsten.alwaysinline!
  (((v ## u64) >> 38) & 0xFF) ## i64

fn w_token_offset_extern(v) (i64) i64
  Tungsten.export!("w_token_offset_extern")
  Tungsten.alwaysinline!
  (((v ## u64) >> 2) & 0xFFFFFF) ## i64

fn w_token_length_extern(v) (i64) i64
  Tungsten.export!("w_token_length_extern")
  Tungsten.alwaysinline!
  (((v ## u64) >> 26) & 0xFFF) ## i64

fn __box_loc_file_off(fid, off) (i64, u64) i64
  Tungsten.alwaysinline!
  (0xFFFE_F000_0000_0000 | (((fid ## u64) & 0x3FFF) << 29) | (off & 0x1FFF_FFFF)) ## i64

fn w_location_point(x, y) (i64, i64) i64
  Tungsten.export!("w_location_point")
  Tungsten.alwaysinline!
  (0xFFFE_E000_0000_0000 | (((x ## u64) & 0x1F_FFFF) << 22) | ((y ## u64) & 0x3F_FFFF)) ## i64

fn w_location_file(file_id, line, col) (i64, i64, i64) i64
  Tungsten.export!("w_location_file")
  Tungsten.alwaysinline!
  (0xFFFE_E800_0000_0000 | (((file_id ## u64) & 0x3FFF) << 29) | (((line ## u64) & 0x3_FFFF) << 11) | ((col ## u64) & 0x7FF)) ## i64

fn w_location_file_offset(file_id, offset) (i64, i64) i64
  Tungsten.export!("w_location_file_offset")
  Tungsten.alwaysinline!
  __box_loc_file_off(file_id, (offset ## u64))

fn w_location_range(file_id, start_offset, length) (i64, i64, i64) i64
  Tungsten.export!("w_location_range")
  Tungsten.alwaysinline!
  pay = (((file_id ## u64) & 0x3FFF) << 29) | (((start_offset ## u64) & 0x7FFF) << 14) | ((length ## u64) & 0x3FFF)
  (0xFFFE_6000_0000_0000 | (pay & 0x07FF_FFFF_FFFF)) ## i64

fn w_location_range_w(fid_v, start_v, len_v) (i64, i64, i64) i64
  Tungsten.export!("w_location_range_w")
  w_location_range(w_to_i64(fid_v), w_to_i64(start_v), w_to_i64(len_v))

fn w_unbox_location_line_extern(v) (i64) i64
  Tungsten.export!("w_unbox_location_line_extern")
  Tungsten.alwaysinline!
  (((v ## u64) >> 11) & 0x3_FFFF) ## i64

fn w_unbox_location_col_extern(v) (i64) i64
  Tungsten.export!("w_unbox_location_col_extern")
  Tungsten.alwaysinline!
  ((v ## u64) & 0x7FF) ## i64

fn w_unbox_location_file_id_extern(v) (i64) i64
  Tungsten.export!("w_unbox_location_file_id_extern")
  Tungsten.alwaysinline!
  (((v ## u64) >> 29) & 0x3FFF) ## i64

fn w_unbox_location_offset_extern(v) (i64) i64
  Tungsten.export!("w_unbox_location_offset_extern")
  Tungsten.alwaysinline!
  ((v ## u64) & 0x1FFF_FFFF) ## i64

fn __loc_populate_from_bytes(src_p, src_len, out_triple) (i64, i64, i64) i64
  cps = 0 ## i64
  off = 0 ## i64
  while off < src_len
    c = raw_load_u8(src_p, off) ## i64
    step = c >= 0xF0 ? 4 : (c >= 0xE0 ? 3 : (c >= 0xC0 ? 2 : 1))
    if step > src_len - off
      step = src_len - off
    off += step
    cps += 1
  n = cps + 1
  lbuf = malloc(n << 2) ## i64
  cbuf = malloc(n << 2) ## i64
  line = 1 ## i64
  col = 1 ## i64
  off = 0 ## i64
  idx = 0 ## i64
  while off < src_len
    c = raw_load_u8(src_p, off) ## i64
    ptr_store_u32(lbuf, idx << 2, line ## u32)
    ptr_store_u32(cbuf, idx << 2, col ## u32)
    if c == 10
      line += 1
      col = 1 ## i64
    else
      col += 1
    step = c >= 0xF0 ? 4 : (c >= 0xE0 ? 3 : (c >= 0xC0 ? 2 : 1))
    if step > src_len - off
      step = src_len - off
    off += step
    idx += 1
  ptr_store_u32(lbuf, idx << 2, line ## u32)
  ptr_store_u32(cbuf, idx << 2, col ## u32)
  ptr_store_u64(out_triple, lbuf ## u64)
  ptr_store_u64(out_triple, 8, cbuf ## u64)
  ptr_store_u64(out_triple, 16, n ## u64)
  0

fn __loc_alloc_file_slot(st_addr, path_p, path_len) (i64, i64, i64) i64
  st = WCompilerArenasState.at(st_addr)
  cnt = st$loc_file_count ## i64
  if cnt >= 0x3FFF
    w_raise_cstr_msg("RuntimeError: source location file/layout table exhausted")
  cap = st$loc_file_cap ## i64
  files = st$loc_files ## i64
  if cnt == cap
    ncap = cap == 0 ? 16 : (cap << 1)
    files = realloc(files, ncap * 32) ## i64
    st$loc_files = files ## u64
    st$loc_file_cap = ncap ## u32
  pcopy = malloc(path_len + 1) ## i64
  if path_len > 0
    memcpy(pcopy, path_p, path_len)
  raw_store_u8(pcopy, path_len, 0)
  ent = WLocFileEntryView.at(files + cnt * 32)
  ent$path = pcopy ## u64
  ent$line_at = 0
  ent$col_at = 0
  ent$len = 0
  ent$path_len = path_len ## u32
  st$loc_file_count = (cnt + 1) ## u32
  cnt + 1

fn __loc_ensure_loaded(ent_addr) (i64) i64
  Tungsten.cold!
  Tungsten.noinline!
  ent = WLocFileEntryView.at(ent_addr)
  if ent$line_at != 0 || ent$path == 0
    return 0
  fd = __ll_open2(ent$path ## i64, 0)
  if fd < 0
    return 0
  fsz = lseek(fd, 0, 2) ## i64
  if fsz < 0
    close(fd)
    return 0
  lseek(fd, 0, 0)
  raw = malloc(fsz + 2) ## i64
  rd = 0 ## i64
  while rd < fsz
    got = read(fd, raw + rd, fsz - rd) ## i64
    if got <= 0
      break
    rd += got
  close(fd)
  src_wv = w_rt_string_n(raw, rd)
  free(raw)
  src_wv = ccall("w_algebra_rewrite_source", src_wv)
  scratch = stack_alloc(48)
  slen = __str_bytes_view(src_wv, scratch)
  sp = ptr_load_u64(scratch) ## i64
  patched = 0 ## i64
  if slen >= 7 && raw_load_u8(sp, 0) == 35 && raw_load_u8(sp, 1) == 33
    nl_p = memchr(sp, 10, slen) ## i64
    if nl_p != 0
      nl_idx = nl_p - sp
      has_bash = false
      bi = 0 ## i64
      while bi + 4 <= nl_idx
        if raw_load_u32(sp, bi) == 0x6873_6162
          has_bash = true
          break
        bi += 1
      if has_bash && nl_idx + 6 <= slen && raw_load_u32(sp, nl_idx + 1) == 0x6365_7865 && raw_load_u8(sp, nl_idx + 5) == 32
        patched = malloc(slen + 1) ## i64
        memcpy(patched, sp, nl_idx + 1)
        raw_store_u8(patched, nl_idx + 1, 35)
        memcpy(patched + nl_idx + 2, sp + nl_idx + 1, slen - (nl_idx + 1))
        sp = patched
        slen += 1
  __loc_populate_from_bytes(sp, slen, scratch + 16)
  if patched != 0
    free(patched)
  ent$line_at = ptr_load_u64(scratch + 16)
  ent$col_at = ptr_load_u64(scratch + 16, 8)
  ent$len = ptr_load_u64(scratch + 16, 16) ## u32
  0

fn w_loc_register_file(path, line_at_arr, col_at_arr) (i64, i64, i64) i64
  Tungsten.export!("w_loc_register_file")
  st_addr = __arenas_state()
  st = WCompilerArenasState.at(st_addr)
  scratch = stack_alloc(16)
  plen = __str_bytes_view(path, scratch)
  pp = ptr_load_u64(scratch) ## i64
  n = __wv_is_array?(line_at_arr) ? (WArrayMetaView.at(__wv_arr_ptr(line_at_arr))$size ## i64) : 0
  cnt = st$loc_file_count ## i64
  files = st$loc_files ## i64
  i = 0 ## i64
  while i < cnt
    ent = WLocFileEntryView.at(files + i * 32)
    if (ent$path_len ## i64) == plen && memcmp(ent$path ## i64, pp, plen) == 0 && (ent$len ## i64) == n && ent$line_at != 0
      same = true
      j = 0 ## i64
      while j < n
        lv = __wv_as_int(w_array_get(line_at_arr, __wv_box_int(j)))
        cv = __wv_as_int(w_array_get(col_at_arr, __wv_box_int(j)))
        el = (((ptr_load_u32(ent$line_at ## i64, j << 2) ## i64) << 32) >> 32)
        ec = (((ptr_load_u32(ent$col_at ## i64, j << 2) ## i64) << 32) >> 32)
        if el != lv || ec != cv
          same = false
          break
        j += 1
      if same
        return i + 1
    i += 1
  fid = __loc_alloc_file_slot(st_addr, pp, plen)
  alloc_n = n > 0 ? n : 1
  lbuf = malloc(alloc_n << 2) ## i64
  cbuf = malloc(alloc_n << 2) ## i64
  j = 0 ## i64
  while j < n
    ptr_store_u32(lbuf, j << 2, __wv_as_int(w_array_get(line_at_arr, __wv_box_int(j))) ## u32)
    ptr_store_u32(cbuf, j << 2, __wv_as_int(w_array_get(col_at_arr, __wv_box_int(j))) ## u32)
    j += 1
  ent = WLocFileEntryView.at((st$loc_files ## i64) + (fid - 1) * 32)
  ent$line_at = lbuf ## u64
  ent$col_at = cbuf ## u64
  ent$len = n ## u32
  fid

fn w_loc_register_source_text(path, source) (i64, i64) i64
  Tungsten.export!("w_loc_register_source_text")
  st_addr = __arenas_state()
  st = WCompilerArenasState.at(st_addr)
  scratch = stack_alloc(64)
  plen = __str_bytes_view(path, scratch)
  pp = ptr_load_u64(scratch) ## i64
  cnt = st$loc_file_count ## i64
  files = st$loc_files ## i64
  if source == 0
    i = 0 ## i64
    while i < cnt
      ent = WLocFileEntryView.at(files + i * 32)
      if (ent$path_len ## i64) == plen && memcmp(ent$path ## i64, pp, plen) == 0
        return i + 1
      i += 1
    return __loc_alloc_file_slot(st_addr, pp, plen)
  slen = __str_bytes_view(source, scratch + 16)
  sp = ptr_load_u64(scratch + 16) ## i64
  __loc_populate_from_bytes(sp, slen, scratch + 32)
  lbuf = ptr_load_u64(scratch + 32) ## i64
  cbuf = ptr_load_u64(scratch + 32, 8) ## i64
  n = ptr_load_u64(scratch + 32, 16) ## i64
  i = 0 ## i64
  while i < cnt
    ent = WLocFileEntryView.at(files + i * 32)
    if (ent$path_len ## i64) == plen && memcmp(ent$path ## i64, pp, plen) == 0
      if ent$line_at == 0
        ent$line_at = lbuf ## u64
        ent$col_at = cbuf ## u64
        ent$len = n ## u32
        return i + 1
      if (ent$len ## i64) == n && memcmp(ent$line_at ## i64, lbuf, n << 2) == 0 && memcmp(ent$col_at ## i64, cbuf, n << 2) == 0
        free(lbuf)
        free(cbuf)
        return i + 1
    i += 1
  fid = __loc_alloc_file_slot(st_addr, pp, plen)
  ent = WLocFileEntryView.at((st$loc_files ## i64) + (fid - 1) * 32)
  ent$line_at = lbuf ## u64
  ent$col_at = cbuf ## u64
  ent$len = n ## u32
  fid

fn w_loc_line_for_offset(file_id, offset) (i64, i64) i64
  Tungsten.export!("w_loc_line_for_offset")
  fid = __unbox_or_raw_i64(file_id)
  off = __unbox_or_raw_i64(offset)
  if fid == -99 && off == 0
    return 1
  st = WCompilerArenasState.at(__arenas_state())
  if fid < 1 || fid > (st$loc_file_count ## i64)
    return -1
  ent_addr = (st$loc_files ## i64) + (fid - 1) * 32
  ent = WLocFileEntryView.at(ent_addr)
  if ent$line_at == 0
    __loc_ensure_loaded(ent_addr)
  if ent$line_at == 0 || off < 0 || off >= (ent$len ## i64)
    return -1
  (((ptr_load_u32(ent$line_at ## i64, off << 2) ## i64) << 32) >> 32)

# The path a file was registered under, or nil.
fn w_loc_path(file_id) (i64) i64
  Tungsten.export!("w_loc_path")
  fid = __unbox_or_raw_i64(file_id)
  st = WCompilerArenasState.at(__arenas_state())
  if fid < 1 || fid > (st$loc_file_count ## i64)
    return 0
  ent = WLocFileEntryView.at((st$loc_files ## i64) + (fid - 1) * 32)
  w_rt_string_n(ent$path ## i64, ent$path_len ## i64)

fn w_loc_col_for_offset(file_id, offset) (i64, i64) i64
  Tungsten.export!("w_loc_col_for_offset")
  fid = __unbox_or_raw_i64(file_id)
  off = __unbox_or_raw_i64(offset)
  st = WCompilerArenasState.at(__arenas_state())
  if fid < 1 || fid > (st$loc_file_count ## i64)
    return -1
  ent_addr = (st$loc_files ## i64) + (fid - 1) * 32
  ent = WLocFileEntryView.at(ent_addr)
  if ent$line_at == 0
    __loc_ensure_loaded(ent_addr)
  if ent$col_at == 0 || off < 0 || off >= (ent$len ## i64)
    return -1
  (((ptr_load_u32(ent$col_at ## i64, off << 2) ## i64) << 32) >> 32)

fn w_location_line(raw) (i64) i64
  Tungsten.export!("w_location_line")
  if raw == 0 || raw == 0xFFFA_0000_0000_0000
    return 0
  fid = (((raw ## u64) >> 29) & 0x3FFF) ## i64
  off = ((raw ## u64) & 0x1FFF_FFFF) ## i64
  __wv_box_int(w_loc_line_for_offset(fid, off))

fn w_location_col(raw) (i64) i64
  Tungsten.export!("w_location_col")
  if raw == 0 || raw == 0xFFFA_0000_0000_0000
    return 0
  fid = (((raw ## u64) >> 29) & 0x3FFF) ## i64
  off = ((raw ## u64) & 0x1FFF_FFFF) ## i64
  __wv_box_int(w_loc_col_for_offset(fid, off))

# ---- AST Node Encoding, Slab Store, & Span/Sparse/Sidecars ----

fn __box_node(kind, sc, off) (i64, i64, u64) i64
  Tungsten.alwaysinline!
  (0xFFFE_6000_0000_0000 | (((kind ## u64) & 0xFF) << 36) | (((sc ## u64) & 3) << 34) | (off & 0xFFFF_FFFF)) ## i64

fn __box_node_compact(kind, payload) (i64, u64) i64
  Tungsten.alwaysinline!
  (0xFFFE_7000_0000_0000 | (((kind ## u64) & 0x1F) << 39) | (payload & 0x3F_FFFF_FFFF)) ## i64

fn __node_offset(v) (i64) u64
  Tungsten.alwaysinline!
  (v ## u64) & 0xFFFF_FFFF

fn __node_sc(v) (i64) i64
  Tungsten.alwaysinline!
  (((v ## u64) & 0x1000_0000_0000) != 0) ? 3 : ((((v ## u64) >> 34) & 3) ## i64)

fn __node_compact_int(v) (i64) i64
  Tungsten.alwaysinline!
  ((((v ## u64) & 0x3F_FFFF_FFFF) << 26) ## i64) >> 26

fn __box_body(off, len) (u64, u64) i64
  Tungsten.alwaysinline!
  (0xFFFE_C000_0000_0000 | ((off & 0x1FFF_FFFF) << 16) | (len & 0xFFFF)) ## i64

fn __body_off(v) (i64) u64
  Tungsten.alwaysinline!
  ((v ## u64) >> 16) & 0x1FFF_FFFF

fn __body_len(v) (i64) u64
  Tungsten.alwaysinline!
  (v ## u64) & 0xFFFF

fn __fmt_i64_dec(val, out_p) (i64, i64) i64
  u = val < 0 ? ((0 ## u64) - (val ## u64)) : (val ## u64)
  rev = stack_alloc(24)
  n = 0 ## i64
  while true
    raw_store_u8(rev, n, (48 + ((u % 10) ## i64)) ## u8)
    n += 1
    u /= 10
    if u == 0
      break
  pos = 0 ## i64
  if val < 0
    raw_store_u8(out_p, 0, 45)
    pos = 1 ## i64
  while n > 0
    n -= 1
    raw_store_u8(out_p, pos, raw_load_u8(rev, n))
    pos += 1
  pos

fn w_node_arena_init() i64
  Tungsten.export!("w_node_arena_init", "void")
  0

fn w_ast_schema_hash_compute() i64
  Tungsten.export!("w_ast_schema_hash_compute")
  Tungsten.alwaysinline!
  0x0000_020D_14A8_08E3

fn w_node_singleton(kind) (i64) i64
  Tungsten.export!("w_node_singleton")
  kid = __unbox_or_raw_i64(kind)
  kid < 32 ? __box_node_compact(kid, 0) : __box_node(kid, 0, 0)

fn w_node_inline_payload(kind, payload) (i64, i64) i64
  Tungsten.export!("w_node_inline_payload")
  kid = kind & 0xFF
  off = (payload ## u64) & 0xFFFF_FFFF
  kid < 32 ? __box_node_compact(kid, off) : __box_node(kid, 0, off)

fn w_ast_int_try_compact(value, format, raw) (i64, i64, i64) i64
  Tungsten.export!("w_ast_int_try_compact")
  if format != 0 || !__wv_is_int?(value)
    return 0
  v = __wv_as_int(value)
  if v < -137438953472 || v > 137438953471
    return 0
  if raw == 0
    return __box_node_compact(20, v ## u64)
  rv = __wv_is_rope?(raw) ? w_rope_flatten(raw) : raw
  if __wv_is_string?(rv)
    scratch = stack_alloc(48)
    rlen = __str_bytes_view(rv, scratch)
    rp = ptr_load_u64(scratch) ## i64
    if rlen >= 1 && rlen <= 13
      dlen = __fmt_i64_dec(v, scratch + 16)
      if rlen == dlen && memcmp(rp, scratch + 16, rlen) == 0
        return __box_node_compact(21, v ## u64)
  0

fn w_node_compact_int_make(kind, value) (i64, i64) i64
  Tungsten.export!("w_node_compact_int_make")
  kid = __unbox_or_raw_i64(kind)
  v = __unbox_or_raw_i64(value)
  __box_node_compact(kid, v ## u64)

fn w_node_compact_int_extern(node) (i64) i64
  Tungsten.export!("w_node_compact_int_extern")
  Tungsten.alwaysinline!
  __wv_box_int(__node_compact_int(node))

fn w_node_compact_int_raw_extern(node) (i64) i64
  Tungsten.export!("w_node_compact_int_raw_extern")
  buf = stack_alloc(24)
  n = __fmt_i64_dec(__node_compact_int(node), buf)
  n <= 5 ? __box_sso_ptr(buf, n) : w_rt_string_n_known_ascii(buf, n, 1)

fn w_node_offset_extern(v) (i64) i64
  Tungsten.export!("w_node_offset_extern")
  Tungsten.alwaysinline!
  __wv_box_int(__node_offset(v) ## i64)

fn w_node_size_class_extern(v) (i64) i64
  Tungsten.export!("w_node_size_class_extern")
  Tungsten.alwaysinline!
  __node_sc(v)

fn w_node_kind_extern(wnode) (i64) i64
  Tungsten.export!("w_node_kind_extern")
  Tungsten.alwaysinline!
  __wv_node_kind(wnode)

fn w_is_node_extern(v) (i64) i64
  Tungsten.export!("w_is_node_extern")
  Tungsten.alwaysinline!
  __wv_is_node?(v) ? 1 : 0

fn w_is_ast_node_full(x, node_sym) (i64, i64) i64
  Tungsten.export!("w_is_ast_node_full")
  Tungsten.inline!
  if x == 0
    return 0
  if __wv_is_node?(x)
    return 1
  if __wv_is_hash?(x)
    v = w_hash_get(x, node_sym)
    return v != 0 ? 1 : 0
  0

fn w_is_ast_node(x) (i64) i64
  Tungsten.export!("w_is_ast_node")
  if x == 0
    return 1
  if __wv_is_node?(x)
    return 2
  if __wv_is_hash?(x)
    st = WCompilerArenasState.at(__ensure_ast_schemas(__arenas_state()))
    v = w_hash_get(x, st$ast_node_key_sym ## i64)
    return v != 0 ? 2 : 1
  1

fn w_node_kind_sym(node, table) (i64, i64) i64
  Tungsten.export!("w_node_kind_sym")
  Tungsten.inline!
  kid = __wv_node_kind(node)
  if kid < 0 || kid > 148
    return 0
  if __wv_is_array?(table)
    am = WArrayMetaView.at(__wv_arr_ptr(table))
    if kid < (am$size ## i64)
      return ptr_load_u64(am$slots ## i64, ((am$start ## i64) + kid) << 3) ## i64
    return 0
  w_array_get(table, __wv_box_int(kid))

fn __node_arena_grow_slow(ast_addr, required) (i64, u64) i64
  Tungsten.cold!
  Tungsten.noinline!
  ast = WAstStoreView.at(ast_addr)
  ncap = ast$node_cap != 0 ? ((ast$node_cap ## u64) << 1) : (500000 ## u64)
  while ncap < required
    ncap <<= 1
  nb = realloc(ast$node_base ## i64, (ncap << 3) ## i64) ## u64
  ast$node_base = nb
  ast$node_cap = ncap ## u32
  0

fn w_node_alloc(kind, sc) (i64, i64) i64
  Tungsten.export!("w_node_alloc", keep: true)
  kid = kind & 0xFF
  sc_i = __unbox_or_raw_i64(sc)
  st = WCompilerArenasState.at(__ensure_ast_schemas(__arenas_state()))
  width = st$ast_width[kid] ## u64
  if kid < 1 || kid > 148 || width == 0 || sc_i < 0 || sc_i >= 4
    w_raise_cstr_msg("RuntimeError: w_node_alloc: invalid kind or layout class")
  ast_addr = __ll_ast_store_addr(0)
  ast = WAstStoreView.at(ast_addr)
  cur = ast$node_cursor ## u64
  if cur == 0
    cur = 1 ## i64
    ast$node_cursor = 1
  req = cur + width
  if req > (ast$node_cap ## u64)
    __node_arena_grow_slow(ast_addr, req)
  ast$node_cursor = req ## u32
  __box_node(kid, sc_i, cur)

fn w_ast_bool_cached(truthy_01) (i64) i64
  Tungsten.export!("w_ast_bool_cached")
  t = __unbox_or_raw_i64(truthy_01)
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  if t != 0
    if ast$bool_node1 == 0
      n = w_node_alloc(39, 0)
      ptr_store_u64(ast$node_base ## i64, (__node_offset(n) << 3) ## i64, 2)
      ast$bool_node1 = n ## u64
    return ast$bool_node1 ## i64
  if ast$bool_node0 == 0
    n = w_node_alloc(39, 0)
    ptr_store_u64(ast$node_base ## i64, (__node_offset(n) << 3) ## i64, 1)
    ast$bool_node0 = n ## u64
  ast$bool_node0 ## i64

fn w_node_field_load(wnode, ivar_offset) (i64, i64) i64
  Tungsten.export!("w_node_field_load")
  Tungsten.alwaysinline!
  off_idx = __unbox_or_raw_i64(ivar_offset) ## u64
  base = WAstStoreView.at(__ll_ast_store_addr(0))$node_base ## i64
  ptr_load_u64(base, ((__node_offset(wnode) + off_idx) << 3) ## i64) ## i64

fn __body_arena_alloc(n) (u64) u64
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  cur = ast$body_cursor ## u64
  req = cur + n
  max_slots = 0x2000_0000 ## u64
  if n > 0xFFFF || req > max_slots
    w_raise_cstr_msg("RuntimeError: AST body arena exceeds packed representation")
  cap = ast$body_cap ## u64
  if req > cap
    ncap = cap != 0 ? cap : (4096 ## u64)
    while ncap < req
      ncap = ncap >= (max_slots >> 1) ? max_slots : (ncap << 1)
    nb = realloc(ast$body_base ## i64, (ncap << 3) ## i64) ## u64
    ast$body_base = nb
    ast$body_cap = ncap ## u32
  ast$body_cursor = req ## u32
  cur

fn w_ast_freeze_if_array(v) (i64) i64
  Tungsten.export!("w_ast_freeze_if_array")
  if __wv_is_body?(v) || !__wv_is_array?(v)
    return v
  ap = __wv_arr_ptr(v)
  am = WArrayMetaView.at(ap)
  if am$ebits != 65
    return v
  n = am$size ## i64
  if n == 0
    return __box_body(0, 0)
  if n < 0
    w_raise_cstr_msg("RuntimeError: AST body length is negative")
  if n > 0xFFFF
    if (am$flags & 32) != 0
      return v
    out = __arr_new_inline_w64(n)
    oa = WArrayMetaView.at(__wv_arr_ptr(out))
    st_idx = am$start ## i64
    i = 0 ## i64
    while i < n
      felt = w_ast_freeze_if_array(ptr_load_u64(am$slots ## i64, (st_idx + i) << 3) ## i64)
      ptr_store_u64(oa$slots ## i64, i << 3, felt ## u64)
      i += 1
    oa$flags = oa$flags | 32
    return out
  off = __body_arena_alloc(n ## u64)
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  st_idx = am$start ## i64
  src_slots = am$slots ## i64
  i = 0 ## i64
  while i < n
    felt = w_ast_freeze_if_array(ptr_load_u64(src_slots, (st_idx + i) << 3) ## i64)
    ptr_store_u64(ast$body_base ## i64, ((off + (i ## u64)) << 3) ## i64, felt ## u64)
    i += 1
  ast$body_count = ast$body_count + 1
  __box_body(off, n ## u64)

fn w_node_field_store(wnode, ivar_offset, value) (i64, i64, i64) i64
  Tungsten.export!("w_node_field_store")
  Tungsten.inline!
  off_idx = __unbox_or_raw_i64(ivar_offset) ## u64
  fv = w_ast_freeze_if_array(value)
  base = WAstStoreView.at(__ll_ast_store_addr(0))$node_base ## i64
  ptr_store_u64(base, ((__node_offset(wnode) + off_idx) << 3) ## i64, fv ## u64)
  fv

fn __ast_body_builder_slot(handle) (i64) i64
  if !__wv_is_int?(handle)
    w_raise_cstr_msg("RuntimeError: AST body builder handle is invalid")
  id = __wv_as_int(handle)
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  if id <= 0 || id >= (ast$body_builders_used ## i64)
    w_raise_cstr_msg("RuntimeError: AST body builder handle is invalid")
  slot_addr = (ast$body_builders ## i64) + id * 24
  if WAstBodyBuilderView.at(slot_addr)$active == 0
    w_raise_cstr_msg("RuntimeError: AST body builder handle is invalid")
  slot_addr

fn w_ast_body_builder_new(initial_capacity) (i64) i64
  Tungsten.export!("w_ast_body_builder_new")
  cap_in = __unbox_or_raw_i64(initial_capacity)
  if cap_in < 0 || cap_in > 0x7FFF_FFFF
    w_raise_cstr_msg("RuntimeError: AST body builder capacity exceeds representation")
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  if ast$body_builders_used == 0
    ast$body_builders_cap = 64
    ast$body_builders = calloc(64, 24) ## u64
    ast$body_builders_used = 1
  id = 0 ## u32
  if ast$body_builder_free != 0
    id = ast$body_builder_free
    ast$body_builder_free = WAstBodyBuilderView.at((ast$body_builders ## i64) + (id ## i64) * 24)$next_free
  else
    if ast$body_builders_used == ast$body_builders_cap
      old_c = ast$body_builders_cap ## i64
      ncap = old_c << 1
      nb = realloc(ast$body_builders ## i64, ncap * 24) ## i64
      memset(nb + old_c * 24, 0, old_c * 24)
      ast$body_builders = nb ## u64
      ast$body_builders_cap = ncap ## u32
    id = ast$body_builders_used
    ast$body_builders_used = id + 1
  slot_addr = (ast$body_builders ## i64) + (id ## i64) * 24
  memset(slot_addr, 0, 24)
  sl = WAstBodyBuilderView.at(slot_addr)
  sl$active = 1
  if cap_in > 0
    sl$cap = cap_in ## u32
    sl$items = malloc(cap_in << 3) ## u64
  __wv_box_int(id ## i64)

fn w_ast_body_builder_push(storage, size, value) (i64, i64, i64) i64
  Tungsten.export!("w_ast_body_builder_push")
  sz = __unbox_or_raw_i64(size)
  if sz < 0 || sz >= 0x7FFF_FFFF
    w_raise_cstr_msg("RuntimeError: AST body builder length exceeds representation")
  slot_addr = __ast_body_builder_slot(storage)
  sl = WAstBodyBuilderView.at(slot_addr)
  if sz != (sl$size ## i64)
    w_raise_cstr_msg("RuntimeError: AST body builder size is corrupt")
  fv = w_ast_freeze_if_array(value)
  if sl$size == sl$cap
    ncap = sl$cap != 0 ? ((sl$cap ## i64) << 1) : 8
    if ncap > 0x7FFF_FFFF
      ncap = 0x7FFF_FFFF
    sl$items = realloc(sl$items ## i64, ncap << 3) ## u64
    sl$cap = ncap ## u32
  ptr_store_u64(sl$items ## i64, (sl$size ## i64) << 3, fv ## u64)
  sl$size = sl$size + 1
  storage

fn w_ast_body_builder_finish(storage, size) (i64, i64) i64
  Tungsten.export!("w_ast_body_builder_finish")
  sz = __unbox_or_raw_i64(size)
  if sz < 0 || sz > 0x7FFF_FFFF
    w_raise_cstr_msg("RuntimeError: AST body builder length exceeds representation")
  slot_addr = __ast_body_builder_slot(storage)
  sl = WAstBodyBuilderView.at(slot_addr)
  if sz != (sl$size ## i64)
    w_raise_cstr_msg("RuntimeError: AST body builder size is corrupt")
  res = __box_body(0, 0)
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  cnt = sl$size ## u64
  if cnt > 0xFFFF
    arr = __arr_new_inline_w64(cnt ## i64)
    am = WArrayMetaView.at(__wv_arr_ptr(arr))
    memcpy(am$slots ## i64, sl$items ## i64, (cnt << 3) ## i64)
    am$flags = am$flags | 32
    res = arr
  elsif cnt > 0
    off = __body_arena_alloc(cnt)
    memcpy((ast$body_base ## i64) + ((off << 3) ## i64), sl$items ## i64, (cnt << 3) ## i64)
    res = __box_body(off, cnt)
    ast$body_count = ast$body_count + 1
  if sl$items != 0
    free(sl$items ## i64)
  sl$items = 0
  sl$size = 0
  sl$cap = 0
  sl$active = 0
  id = __wv_as_int(storage) ## u32
  sl$next_free = ast$body_builder_free
  ast$body_builder_free = id
  res

fn w_ast_extra_reset() i64
  Tungsten.export!("w_ast_extra_reset", "void")
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  used = ast$body_builders_used ## i64
  bb = ast$body_builders ## i64
  i = 1 ## i64
  while i < used
    sl = WAstBodyBuilderView.at(bb + i * 24)
    if sl$items != 0
      free(sl$items ## i64)
      sl$items = 0
    i += 1
  if bb != 0
    memset(bb, 0, (ast$body_builders_cap ## i64) * 24)
    ast$body_builders_used = 1
  else
    ast$body_builders_used = 0
  ast$body_builder_free = 0
  ast$body_cursor = 0
  ast$body_count = 0
  0

# ---- Span Table, Sidecars, & Sparse Metadata ----

fn __loc_is_empty?(v) (i64) bool
  Tungsten.alwaysinline!
  v == 0 || v == 0xFFFA_0000_0000_0000

fn __span_load_raw(off) (u32) u64
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  p = off >> 12
  if p >= ast$span_pages_cap
    return 0
  page = ptr_load_u64(ast$span_pages ## i64, (p ## i64) << 3) ## i64
  page == 0 ? 0 : ptr_load_u64(page, ((off & 4095) ## i64) << 3)

fn __span_store_raw(off, entry) (u32, u64) i64
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  p = off >> 12
  if p >= ast$span_pages_cap
    old_cap = ast$span_pages_cap ## i64
    ncap = old_cap != 0 ? (old_cap << 1) : 256
    while ncap <= (p ## i64)
      ncap <<= 1
    np = realloc(ast$span_pages ## i64, ncap << 3) ## i64
    memset(np + (old_cap << 3), 0, (ncap - old_cap) << 3)
    ast$span_pages = np ## u64
    ast$span_pages_cap = ncap ## u32
  page = ptr_load_u64(ast$span_pages ## i64, (p ## i64) << 3) ## i64
  if page == 0
    if entry == 0
      return 0
    if ast$span_pool_used < ast$span_pool_count
      pu = ast$span_pool_used ## i64
      page = ptr_load_u64(ast$span_pool_pages ## i64, pu << 3) ## i64
      ast$span_pool_used = (pu + 1) ## u32
    else
      page = calloc(4096, 8) ## i64
      if ast$span_pool_count == ast$span_pool_cap
        pcap = ast$span_pool_cap != 0 ? ((ast$span_pool_cap ## i64) << 1) : 64
        ast$span_pool_pages = realloc(ast$span_pool_pages ## i64, pcap << 3) ## u64
        ast$span_pool_cap = pcap ## u32
      pc = ast$span_pool_count ## i64
      ptr_store_u64(ast$span_pool_pages ## i64, pc << 3, page ## u64)
      ast$span_pool_count = (pc + 1) ## u32
      ast$span_pool_used = ast$span_pool_count
    ptr_store_u64(ast$span_pages ## i64, (p ## i64) << 3, page ## u64)
    if ast$span_dirty_count == ast$span_dirty_cap
      dcap = ast$span_dirty_cap != 0 ? ((ast$span_dirty_cap ## i64) << 1) : 64
      ast$span_dirty_pages = realloc(ast$span_dirty_pages ## i64, dcap << 2) ## u64
      ast$span_dirty_cap = dcap ## u32
    dc = ast$span_dirty_count ## i64
    ptr_store_u32(ast$span_dirty_pages ## i64, dc << 2, p)
    ast$span_dirty_count = (dc + 1) ## u32
  slot_off = ((off & 4095) ## i64) << 3
  prev = ptr_load_u64(page, slot_off)
  if prev == 0 && entry != 0
    ast$span_count = ast$span_count + 1
  elsif prev != 0 && entry == 0
    ast$span_count = ast$span_count - 1
  ptr_store_u64(page, slot_off, entry)
  0

fn __span_try_pack(loc, loc_end, out_p) (i64, i64, i64) bool
  l = __loc_is_empty?(loc) ? 0 : loc
  le = __loc_is_empty?(loc_end) ? 0 : loc_end
  if l == 0 && le == 0
    ptr_store_u64(out_p, 0)
    return true
  if l != 0 && __wv_is_location?(l) && (((l ## u64) >> 43) & 3) == 2
    fid = ((l ## u64) >> 29) & 0x3FFF
    s_off = (l ## u64) & 0x1FFF_FFFF
    if le == 0
      ptr_store_u64(out_p, ((1 ## u64) << 63) | (fid << 49) | (s_off << 20))
      return true
    if __wv_is_location?(le) && (((le ## u64) >> 43) & 3) == 2 && (((le ## u64) >> 29) & 0x3FFF) == fid
      e_off = (le ## u64) & 0x1FFF_FFFF
      if e_off >= s_off && (e_off - s_off) <= 0x7FFFF
        ptr_store_u64(out_p, ((1 ## u64) << 63) | (fid << 49) | (s_off << 20) | ((1 ## u64) << 19) | (e_off - s_off))
        return true
  false

fn __span_unpack_entry(entry, out_pair) (u64, i64) i64
  if entry == 0
    ptr_store_u64(out_pair, 0)
    ptr_store_u64(out_pair, 8, 0)
    return 0
  if (entry >> 63) != 0
    fid = ((entry >> 49) & 0x3FFF) ## i64
    s_off = (entry >> 20) & 0x1FFF_FFFF
    ptr_store_u64(out_pair, __box_loc_file_off(fid, s_off) ## u64)
    if (entry & ((1 ## u64) << 19)) != 0
      delta = entry & 0x7FFFF
      ptr_store_u64(out_pair, 8, __box_loc_file_off(fid, s_off + delta) ## u64)
    else
      ptr_store_u64(out_pair, 8, 0)
    return 0
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  idx = (entry & 0xFFFF_FFFF) ## u32
  if idx >= 1 && idx <= ast$span_ovf_count
    sp = WAstSpanPairView.at((ast$span_ovf ## i64) + ((idx - 1) ## i64) * 16)
    ptr_store_u64(out_pair, sp$loc)
    ptr_store_u64(out_pair, 8, sp$loc_end)
  else
    ptr_store_u64(out_pair, 0)
    ptr_store_u64(out_pair, 8, 0)
  0

fn __span_set_off(off, loc, loc_end) (u32, i64, i64) i64
  scratch = stack_alloc(8)
  if __span_try_pack(loc, loc_end, scratch)
    packed = ptr_load_u64(scratch)
    if packed == 0 && __span_load_raw(off) == 0
      return 0
    __span_store_raw(off, packed)
    return 0
  l = __loc_is_empty?(loc) ? 0 : loc
  le = __loc_is_empty?(loc_end) ? 0 : loc_end
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  if ast$span_ovf_count == ast$span_ovf_cap
    ncap = ast$span_ovf_cap != 0 ? ((ast$span_ovf_cap ## i64) << 1) : 64
    ast$span_ovf = realloc(ast$span_ovf ## i64, ncap * 16) ## u64
    ast$span_ovf_cap = ncap ## u32
  idx = ast$span_ovf_count + 1
  ast$span_ovf_count = idx
  sp = WAstSpanPairView.at((ast$span_ovf ## i64) + ((idx - 1) ## i64) * 16)
  sp$loc = l ## u64
  sp$loc_end = le ## u64
  __span_store_raw(off, idx ## u64)
  0

fn __span_reset() i64
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  dc = ast$span_dirty_count ## i64
  dp = ast$span_dirty_pages ## i64
  pages = ast$span_pages ## i64
  i = 0 ## i64
  while i < dc
    p = ptr_load_u32(dp, i << 2) ## i64
    page = ptr_load_u64(pages, p << 3) ## i64
    if page != 0
      memset(page, 0, 32768)
      ptr_store_u64(pages, p << 3, 0)
    i += 1
  ast$span_dirty_count = 0
  ast$span_pool_used = 0
  ast$span_ovf_count = 0
  ast$span_count = 0
  0

fn w_ast_span_set(node, loc, loc_end) (i64, i64, i64) i64
  Tungsten.export!("w_ast_span_set")
  if __wv_is_node?(node) && ((node ## u64) & 0x1000_0000_0000) == 0
    off = __node_offset(node) ## u32
    if __loc_is_empty?(loc) && __loc_is_empty?(loc_end)
      if __span_load_raw(off) != 0
        __span_store_raw(off, 0)
      return node
    if off >= 1
      __span_set_off(off, loc, loc_end)
  node

fn __span_get_one(node, is_end) (i64, i64) i64
  if __wv_is_node?(node) && ((node ## u64) & 0x1000_0000_0000) == 0
    entry = __span_load_raw(__node_offset(node) ## u32)
    if entry == 0
      return 0
    pair = stack_alloc(16)
    __span_unpack_entry(entry, pair)
    return (is_end != 0 ? ptr_load_u64(pair, 8) : ptr_load_u64(pair)) ## i64
  3

fn __span_set_one(node, is_end, value) (i64, i64, i64) bool
  if __wv_is_node?(node) && ((node ## u64) & 0x1000_0000_0000) == 0
    off = __node_offset(node) ## u32
    if off >= 1
      pair = stack_alloc(16)
      ptr_store_u64(pair, 0)
      ptr_store_u64(pair, 8, 0)
      entry = __span_load_raw(off)
      if entry != 0
        __span_unpack_entry(entry, pair)
      loc = is_end != 0 ? (ptr_load_u64(pair) ## i64) : value
      loc_end = is_end != 0 ? value : (ptr_load_u64(pair, 8) ## i64)
      __span_set_off(off, loc, loc_end)
      return true
  false

fn __sidecar_find(keys, cap, node_u) (i64, u32, u64) u32
  Tungsten.alwaysinline!
  if cap == 0
    return 0xFFFF_FFFF
  mask = (cap - 1) ## u64
  slot = __sparse_hash_u64(node_u) & mask
  while true
    k = ptr_load_u64(keys, (slot << 3) ## i64)
    if k == 0
      return 0xFFFF_FFFF
    if k == node_u
      return slot ## u32
    slot = (slot + 1) & mask
  0xFFFF_FFFF

fn __analysis_grow(ncap) (i64) i64
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  keys = calloc(ncap, 8) ## i64
  vals = calloc(ncap, 8) ## i64
  mask = (ncap - 1) ## u64
  old_cap = ast$analysis_cap ## i64
  ok = ast$analysis_keys ## i64
  ov = ast$analysis_values ## i64
  i = 0 ## i64
  while i < old_cap
    k = ptr_load_u64(ok, i << 3)
    if k != 0
      s = __sparse_hash_u64(k) & mask
      while ptr_load_u64(keys, (s << 3) ## i64) != 0
        s = (s + 1) & mask
      ptr_store_u64(keys, (s << 3) ## i64, k)
      ptr_store_u64(vals, (s << 3) ## i64, ptr_load_u64(ov, i << 3))
    i += 1
  if ok != 0
    free(ok)
    free(ov)
  ast$analysis_keys = keys ## u64
  ast$analysis_values = vals ## u64
  ast$analysis_cap = ncap ## u32
  0

fn w_ast_analysis_set(node, value) (i64, i64) i64
  Tungsten.export!("w_ast_analysis_set")
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  if ast$analysis_cap == 0
    __analysis_grow(1024)
  if ((ast$analysis_count ## i64) + 1) * 10 >= (ast$analysis_cap ## i64) * 7
    __analysis_grow((ast$analysis_cap ## i64) << 1)
  nu = node ## u64
  mask = (ast$analysis_cap - 1) ## u64
  keys = ast$analysis_keys ## i64
  s = __sparse_hash_u64(nu) & mask
  while true
    k = ptr_load_u64(keys, (s << 3) ## i64)
    if k == 0
      ptr_store_u64(keys, (s << 3) ## i64, nu)
      ast$analysis_count = ast$analysis_count + 1
      break
    if k == nu
      break
    s = (s + 1) & mask
  ptr_store_u64(ast$analysis_values ## i64, (s << 3) ## i64, value ## u64)
  value

fn w_ast_analysis_get(node) (i64) i64
  Tungsten.export!("w_ast_analysis_get")
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  if ast$analysis_count == 0
    return 0
  s = __sidecar_find(ast$analysis_keys ## i64, ast$analysis_cap, node ## u64)
  s == 0xFFFF_FFFF ? 0 : (ptr_load_u64(ast$analysis_values ## i64, (s ## i64) << 3) ## i64)

fn __layout_grow(ncap) (i64) i64
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  keys = calloc(ncap, 8) ## i64
  vals = calloc(ncap, 24) ## i64
  mask = (ncap - 1) ## u64
  old_cap = ast$layout_cap ## i64
  ok = ast$layout_keys ## i64
  ov = ast$layout_values ## i64
  i = 0 ## i64
  while i < old_cap
    k = ptr_load_u64(ok, i << 3)
    if k != 0
      s = __sparse_hash_u64(k) & mask
      while ptr_load_u64(keys, (s << 3) ## i64) != 0
        s = (s + 1) & mask
      ptr_store_u64(keys, (s << 3) ## i64, k)
      memcpy(vals + (s ## i64) * 24, ov + i * 24, 24)
    i += 1
  if ok != 0
    free(ok)
    free(ov)
  ast$layout_keys = keys ## u64
  ast$layout_values = vals ## u64
  ast$layout_cap = ncap ## u32
  0

fn __layout_find_or_insert(node_u) (u64) i64
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  if ast$layout_cap == 0
    __layout_grow(256)
  if ((ast$layout_count ## i64) + 1) * 10 >= (ast$layout_cap ## i64) * 7
    __layout_grow((ast$layout_cap ## i64) << 1)
  mask = (ast$layout_cap - 1) ## u64
  keys = ast$layout_keys ## i64
  s = __sparse_hash_u64(node_u) & mask
  while true
    k = ptr_load_u64(keys, (s << 3) ## i64)
    if k == 0
      ptr_store_u64(keys, (s << 3) ## i64, node_u)
      ast$layout_count = ast$layout_count + 1
      break
    if k == node_u
      break
    s = (s + 1) & mask
  (ast$layout_values ## i64) + (s ## i64) * 24

fn w_ast_ivar_offsets_set(node, value) (i64, i64) i64
  Tungsten.export!("w_ast_ivar_offsets_set")
  lv = WAstLayoutValView.at(__layout_find_or_insert(node ## u64))
  lv$ivar_offsets = value ## u64
  lv$present = lv$present | 1
  value

fn w_ast_ivar_offsets_get(node) (i64) i64
  Tungsten.export!("w_ast_ivar_offsets_get")
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  if ast$layout_count == 0
    return 0
  s = __sidecar_find(ast$layout_keys ## i64, ast$layout_cap, node ## u64)
  if s == 0xFFFF_FFFF
    return 0
  lv = WAstLayoutValView.at((ast$layout_values ## i64) + (s ## i64) * 24)
  (lv$present & 1) != 0 ? (lv$ivar_offsets ## i64) : 0

fn w_ast_ivar_count_set(node, value) (i64, i64) i64
  Tungsten.export!("w_ast_ivar_count_set")
  lv = WAstLayoutValView.at(__layout_find_or_insert(node ## u64))
  lv$ivar_count = value ## u64
  lv$present = lv$present | 2
  value

fn w_ast_ivar_count_get(node) (i64) i64
  Tungsten.export!("w_ast_ivar_count_get")
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  if ast$layout_count == 0
    return 0
  s = __sidecar_find(ast$layout_keys ## i64, ast$layout_cap, node ## u64)
  if s == 0xFFFF_FFFF
    return 0
  lv = WAstLayoutValView.at((ast$layout_values ## i64) + (s ## i64) * 24)
  (lv$present & 2) != 0 ? (lv$ivar_count ## i64) : 0

fn w_ast_sparse_init() i64
  Tungsten.export!("w_ast_sparse_init", "void")
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  if ast$sparse_cap != 0
    return 0
  ast$sparse_cap = 128
  ast$sparse_keys = calloc(128, 8) ## u64
  ast$sparse_heads = malloc(128 << 2) ## u64
  ast$sparse_count = 0
  ast$sparse_rec_cap = 128
  ast$sparse_records = malloc(128 * 24) ## u64
  ast$sparse_rec_cursor = 0
  0

fn __sparse_grow_map(ncap) (i64) i64
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  nkeys = calloc(ncap, 8) ## i64
  nheads = malloc(ncap << 2) ## i64
  mask = (ncap - 1) ## u64
  old_cap = ast$sparse_cap ## i64
  ok = ast$sparse_keys ## i64
  oh = ast$sparse_heads ## i64
  i = 0 ## i64
  while i < old_cap
    k = ptr_load_u64(ok, i << 3)
    if k != 0
      s = __sparse_hash_u64(k) & mask
      while ptr_load_u64(nkeys, (s << 3) ## i64) != 0
        s = (s + 1) & mask
      ptr_store_u64(nkeys, (s << 3) ## i64, k)
      ptr_store_u32(nheads, (s << 2) ## i64, ptr_load_u32(oh, i << 2))
    i += 1
  free(ok)
  free(oh)
  ast$sparse_keys = nkeys ## u64
  ast$sparse_heads = nheads ## u64
  ast$sparse_cap = ncap ## u32
  0

fn __sparse_find(node_u) (u64) u32
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  if ast$sparse_count == 0
    return 0xFFFF_FFFF
  __sidecar_find(ast$sparse_keys ## i64, ast$sparse_cap, node_u)

fn __sparse_find_or_insert(node_u) (u64) u32
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  if ast$sparse_cap == 0
    w_ast_sparse_init()
  if ((ast$sparse_count ## i64) + 1) * 10 >= (ast$sparse_cap ## i64) * 7
    __sparse_grow_map((ast$sparse_cap ## i64) << 1)
  mask = (ast$sparse_cap - 1) ## u64
  keys = ast$sparse_keys ## i64
  heads = ast$sparse_heads ## i64
  s = __sparse_hash_u64(node_u) & mask
  while true
    k = ptr_load_u64(keys, (s << 3) ## i64)
    if k == 0
      ptr_store_u64(keys, (s << 3) ## i64, node_u)
      ptr_store_u32(heads, (s << 2) ## i64, 0xFFFF_FFFF)
      ast$sparse_count = ast$sparse_count + 1
      return s ## u32
    if k == node_u
      return s ## u32
    s = (s + 1) & mask
  0

fn __typed_sparse_kind(sym) (i64) u8
  Tungsten.alwaysinline!
  if sym == (wvalue_bits(:loc) ## i64)
    return 4
  if sym == (wvalue_bits(:loc_end) ## i64)
    return 5
  if sym == (wvalue_bits(:lowering_analysis) ## i64)
    return 1
  if sym == (wvalue_bits(:ivar_offsets) ## i64)
    return 2
  if sym == (wvalue_bits(:ivar_count) ## i64)
    return 3
  0

fn w_ast_sparse_set(node, sym_in, value) (i64, i64, i64) i64
  Tungsten.export!("w_ast_sparse_set")
  sym = __sym_canonical_fast(sym_in)
  tk = __typed_sparse_kind(sym)
  if tk == 4 && __span_set_one(node, 0, value)
    return value
  if tk == 5 && __span_set_one(node, 1, value)
    return value
  if tk == 1
    return w_ast_analysis_set(node, value)
  if tk == 2
    return w_ast_ivar_offsets_set(node, value)
  if tk == 3
    return w_ast_ivar_count_set(node, value)
  st = WCompilerArenasState.at(__arenas_state())
  su = sym ## u64
  nu = node ## u64
  st$sparse_sym_bloom = st$sparse_sym_bloom | ((1 ## u64) << (((su >> 4) ^ (su >> 10) ^ (su >> 16)) & 63))
  ph = (nu >> 4) ^ (nu >> 18) ^ ((su >> 4) * 0x9E37_79B9_7F4A_7C15)
  pidx = ((ph >> 6) & 63) ## i64
  st$sparse_pair_bloom[pidx] = st$sparse_pair_bloom[pidx] | ((1 ## u64) << (ph & 63))
  fv = w_ast_freeze_if_array(value)
  slot = __sparse_find_or_insert(nu)
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  heads = ast$sparse_heads ## i64
  recs = ast$sparse_records ## i64
  ri = ptr_load_u32(heads, (slot ## i64) << 2)
  while ri != 0xFFFF_FFFF
    rv = WAstSparseRecView.at(recs + (ri ## i64) * 24)
    if rv$sym == sym
      rv$val = fv ## u64
      return fv
    ri = rv$next_idx
  if ast$sparse_rec_cursor >= ast$sparse_rec_cap
    ncap = (ast$sparse_rec_cap ## i64) << 1
    recs = realloc(recs, ncap * 24) ## i64
    ast$sparse_records = recs ## u64
    ast$sparse_rec_cap = ncap ## u32
  new_idx = ast$sparse_rec_cursor
  ast$sparse_rec_cursor = new_idx + 1
  rv = WAstSparseRecView.at(recs + (new_idx ## i64) * 24)
  rv$sym = sym
  rv$next_idx = ptr_load_u32(heads, (slot ## i64) << 2)
  rv$val = fv ## u64
  ptr_store_u32(heads, (slot ## i64) << 2, new_idx)
  fv

fn w_ast_sparse_get(node, sym_in) (i64, i64) i64
  Tungsten.export!("w_ast_sparse_get")
  sym = __sym_canonical_fast(sym_in)
  tk = __typed_sparse_kind(sym)
  if tk != 0
    if tk == 4
      r = __span_get_one(node, 0)
      if r != 3
        return r
    elsif tk == 5
      r = __span_get_one(node, 1)
      if r != 3
        return r
    elsif tk == 1
      return w_ast_analysis_get(node)
    elsif tk == 2
      return w_ast_ivar_offsets_get(node)
    elsif tk == 3
      return w_ast_ivar_count_get(node)
  st = WCompilerArenasState.at(__arenas_state())
  su = sym ## u64
  if (st$sparse_sym_bloom & ((1 ## u64) << (((su >> 4) ^ (su >> 10) ^ (su >> 16)) & 63))) == 0
    return 0
  nu = node ## u64
  ph = (nu >> 4) ^ (nu >> 18) ^ ((su >> 4) * 0x9E37_79B9_7F4A_7C15)
  if (st$sparse_pair_bloom[((ph >> 6) & 63) ## i64] & ((1 ## u64) << (ph & 63))) == 0
    return 0
  slot = __sparse_find(nu)
  if slot == 0xFFFF_FFFF
    return 0
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  recs = ast$sparse_records ## i64
  ri = ptr_load_u32(ast$sparse_heads ## i64, (slot ## i64) << 2)
  while ri != 0xFFFF_FFFF
    rv = WAstSparseRecView.at(recs + (ri ## i64) * 24)
    if rv$sym == sym
      return rv$val ## i64
    ri = rv$next_idx
  0

fn w_ast_sparse_copy(src_node, dst_node) (i64, i64) i64
  Tungsten.export!("w_ast_sparse_copy")
  if __wv_is_node?(src_node) && ((src_node ## u64) & 0x1000_0000_0000) == 0 && __wv_is_node?(dst_node) && ((dst_node ## u64) & 0x1000_0000_0000) == 0
    se = __span_load_raw(__node_offset(src_node) ## u32)
    if se != 0
      pair = stack_alloc(16)
      __span_unpack_entry(se, pair)
      __span_set_off(__node_offset(dst_node) ## u32, ptr_load_u64(pair) ## i64, ptr_load_u64(pair, 8) ## i64)
  av = w_ast_analysis_get(src_node)
  if av != 0
    w_ast_analysis_set(dst_node, av)
  ov = w_ast_ivar_offsets_get(src_node)
  if ov != 0
    w_ast_ivar_offsets_set(dst_node, ov)
  cv = w_ast_ivar_count_get(src_node)
  if cv != 0
    w_ast_ivar_count_set(dst_node, cv)
  slot = __sparse_find(src_node ## u64)
  if slot == 0xFFFF_FFFF
    return dst_node
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  recs = ast$sparse_records ## i64
  ri = ptr_load_u32(ast$sparse_heads ## i64, (slot ## i64) << 2)
  while ri != 0xFFFF_FFFF
    rv = WAstSparseRecView.at(recs + (ri ## i64) * 24)
    nsym = rv$sym
    nval = rv$val ## i64
    nxt = rv$next_idx
    w_ast_sparse_set(dst_node, nsym, nval)
    recs = ast$sparse_records ## i64
    ri = nxt
  dst_node

fn w_ast_sparse_reset() i64
  Tungsten.export!("w_ast_sparse_reset", "void")
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  if ast$sparse_keys != 0
    memset(ast$sparse_keys ## i64, 0, (ast$sparse_cap ## i64) << 3)
  ast$sparse_count = 0
  ast$sparse_rec_cursor = 0
  st_addr = ptr_load_u64(__ll_arena_state_slot_addr(0)) ## i64
  if st_addr != 0
    st = WCompilerArenasState.at(st_addr)
    st$sparse_sym_bloom = 0
    i = 0 ## i64
    while i < 64
      st$sparse_pair_bloom[i] = 0
      i += 1
  if ast$analysis_keys != 0
    memset(ast$analysis_keys ## i64, 0, (ast$analysis_cap ## i64) << 3)
    memset(ast$analysis_values ## i64, 0, (ast$analysis_cap ## i64) << 3)
  ast$analysis_count = 0
  if ast$layout_keys != 0
    memset(ast$layout_keys ## i64, 0, (ast$layout_cap ## i64) << 3)
    memset(ast$layout_values ## i64, 0, (ast$layout_cap ## i64) * 24)
  ast$layout_count = 0
  0

fn w_node_arena_reset() i64
  Tungsten.export!("w_node_arena_reset", "void")
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  ast$node_cursor = 1
  __span_reset()
  w_ast_sparse_reset()
  w_ast_extra_reset()
  ast$bool_node0 = 0
  ast$bool_node1 = 0
  gen = ast$generation == 0 ? 2 : (ast$generation + 1)
  if gen == 0
    gen = 1 ## i64
  ast$generation = gen
  0

fn w_ast_store_reset(reserved) (i64) i64
  Tungsten.export!("w_ast_store_reset")
  w_node_arena_reset()
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  ast$generation ## i64

fn w_ast_store_generation(reserved) (i64) i64
  Tungsten.export!("w_ast_store_generation")
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  if ast$generation == 0
    ast$generation = 1
  ast$generation ## i64

fn w_ast_stats_dump(reserved) (i64) i64
  Tungsten.export!("w_ast_stats_dump")
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  words = ast$node_cursor > 1 ? ((ast$node_cursor - 1) ## i64) : 0
  m = w_str_concat(wvalue_bits("--- AST stats: exact-width word arena ---\n  node  "), w_int_to_s_fast(words))
  m = w_str_concat(m, wvalue_bits(" words\n  body  "))
  m = w_str_concat(m, w_int_to_s_fast(ast$body_count ## i64))
  m = w_str_concat(m, wvalue_bits(" arrays ("))
  m = w_str_concat(m, w_int_to_s_fast(ast$body_cursor ## i64))
  m = w_str_concat(m, wvalue_bits(" w64 slots)\n  span  "))
  m = w_str_concat(m, w_int_to_s_fast(ast$span_count ## i64))
  m = w_str_concat(m, wvalue_bits(" spans\n  sparse "))
  m = w_str_concat(m, w_int_to_s_fast(ast$sparse_count ## i64))
  m = w_str_concat(m, wvalue_bits(" generic/"))
  m = w_str_concat(m, w_int_to_s_fast(ast$sparse_rec_cursor ## i64))
  m = w_str_concat(m, wvalue_bits(" records\n"))
  scratch = stack_alloc(16)
  mlen = __str_bytes_view(m, scratch)
  write(2, ptr_load_u64(scratch) ## i64, mlen)
  0

# ---- AST String-Intern Table ----

fn __intern_grow_map(ncap) (i64) i64
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  nh = calloc(ncap, 8) ## i64
  nids = calloc(ncap, 4) ## i64
  mask = (ncap - 1) ## u64
  old_cap = ast$intern_cap ## i64
  oh = ast$intern_hashes ## i64
  oids = ast$intern_ids ## i64
  i = 0 ## i64
  while i < old_cap
    h = ptr_load_u64(oh, i << 3)
    if h != 0
      s = h & mask
      while ptr_load_u64(nh, (s << 3) ## i64) != 0
        s = (s + 1) & mask
      ptr_store_u64(nh, (s << 3) ## i64, h)
      ptr_store_u32(nids, (s << 2) ## i64, ptr_load_u32(oids, i << 2))
    i += 1
  free(oh)
  free(oids)
  ast$intern_hashes = nh ## u64
  ast$intern_ids = nids ## u64
  ast$intern_cap = ncap ## u32
  0

fn __intern_ensure_ready() i64
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  if ast$intern_next_id == 0
    ast$intern_next_id = 1
  if ast$intern_cap == 0
    ast$intern_cap = 4096
    ast$intern_hashes = calloc(4096, 8) ## u64
    ast$intern_ids = calloc(4096, 4) ## u64
    ast$intern_values_cap = 4096
    ast$intern_values = calloc(4096, 8) ## u64
  if ((ast$intern_count ## i64) + 1) * 10 >= (ast$intern_cap ## i64) * 7
    __intern_grow_map((ast$intern_cap ## i64) << 1)
  0

fn __intern_record_new(slot, h, stored_str) (u64, u64, i64) u32
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  id = ast$intern_next_id
  ast$intern_next_id = id + 1
  if id >= ast$intern_values_cap
    ncap = (ast$intern_values_cap ## i64) << 1
    ast$intern_values = realloc(ast$intern_values ## i64, ncap << 3) ## u64
    ast$intern_values_cap = ncap ## u32
  ptr_store_u64(ast$intern_values ## i64, (id ## i64) << 3, stored_str ## u64)
  ptr_store_u64(ast$intern_hashes ## i64, (slot << 3) ## i64, h)
  ptr_store_u32(ast$intern_ids ## i64, (slot << 2) ## i64, id)
  ast$intern_count = ast$intern_count + 1
  id

fn __intern_id_for_inline(canon) (i64) u32
  __intern_ensure_ready()
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  h = __sparse_hash_u64(canon ## u64)
  if h == 0
    h = 1 ## i64
  mask = (ast$intern_cap - 1) ## u64
  hashes = ast$intern_hashes ## i64
  ids = ast$intern_ids ## i64
  vals = ast$intern_values ## i64
  s = h & mask
  while true
    sh = ptr_load_u64(hashes, (s << 3) ## i64)
    if sh == h
      id = ptr_load_u32(ids, (s << 2) ## i64)
      if (ptr_load_u64(vals, (id ## i64) << 3) ## i64) == canon
        return id
    elsif sh == 0
      break
    s = (s + 1) & mask
  __intern_record_new(s, h, canon)

fn __intern_id_for_bytes(p, len) (i64, i64) u32
  if len <= 5
    return __intern_id_for_inline(__box_sso_ptr(p, len))
  __intern_ensure_ready()
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  h = w_rt_hash_wyhash(p, len) ## u64
  if h == 0
    h = 1 ## i64
  mask = (ast$intern_cap - 1) ## u64
  hashes = ast$intern_hashes ## i64
  ids = ast$intern_ids ## i64
  vals = ast$intern_values ## i64
  scratch = stack_alloc(16)
  s = h & mask
  while true
    sh = ptr_load_u64(hashes, (s << 3) ## i64)
    if sh == h
      id = ptr_load_u32(ids, (s << 2) ## i64)
      ev = ptr_load_u64(vals, (id ## i64) << 3) ## i64
      elen = __str_bytes_view(ev, scratch)
      if elen == len && memcmp(ptr_load_u64(scratch) ## i64, p, len) == 0
        return id
    elsif sh == 0
      break
    s = (s + 1) & mask
  __intern_record_new(s, h, w_rt_string_n(p, len))

fn w_ast_intern_node(kind, str_in) (i64, i64) i64
  Tungsten.export!("w_ast_intern_node")
  str = __wv_is_rope?(str_in) ? w_rope_flatten(str_in) : str_in
  id = 0 ## u32
  if __wv_is_stringy?(str) && (((str ## u64) >> 1) & 7) <= 5
    id = __intern_id_for_inline((((str ## u64) & 0xFFFF_FFFF_FFFF_FFFE) ## i64))
  else
    scratch = stack_alloc(16)
    slen = __str_bytes_view(str, scratch)
    id = __intern_id_for_bytes(ptr_load_u64(scratch) ## i64, slen)
  kid = kind & 0xFF
  kid < 32 ? __box_node_compact(kid, id ## u64) : __box_node(kid, 0, id ## u64)

fn w_ast_intern_str_of(node) (i64) i64
  Tungsten.export!("w_ast_intern_str_of")
  Tungsten.inline!
  u = node ## u64
  id = ((u & 0x1000_0000_0000) != 0 ? (u & 0x3F_FFFF_FFFF) : (u & 0xFFFF_FFFF)) ## u32
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  if id == 0 || id >= ast$intern_next_id
    return 0
  ptr_load_u64(ast$intern_values ## i64, (id ## i64) << 3) ## i64

# ---- AST Reflection & Pre-Order Store Linearization ----

fn w_ast_kind(node) (i64) i64
  Tungsten.export!("w_ast_kind")
  if node == 0
    return 0
  st = WCompilerArenasState.at(__ensure_ast_schemas(__arenas_state()))
  if __wv_is_node?(node)
    kid = __wv_node_kind(node)
    return (kid >= 0 && kid <= 148) ? (st$ast_kind_sym[kid] ## i64) : 0
  if __wv_is_hash?(node)
    return w_hash_get(node, st$ast_node_key_sym ## i64)
  0

fn w_ast_get(node, sym) (i64, i64) i64
  Tungsten.export!("w_ast_get")
  if node == 0
    return 0
  if __wv_is_node?(node)
    kid = __wv_node_kind(node)
    if kid >= 1 && kid <= 148
      st = WCompilerArenasState.at(__ensure_ast_schemas(__arenas_state()))
      csym = __sym_canonical_fast(sym) ## u64
      storage = st$ast_storage[kid]
      fbase = kid * 6
      if storage == 1 || storage == 2
        fc = st$ast_fc[kid] ## i64
        i = 0 ## i64
        while i < fc
          if st$ast_field_sym[fbase + i] == csym
            base = WAstStoreView.at(__ll_ast_store_addr(0))$node_base ## i64
            return ptr_load_u64(base, ((__node_offset(node) + (i ## u64)) << 3) ## i64) ## i64
          i += 1
      elsif storage == 4
        if st$ast_field_sym[fbase] == csym
          return w_ast_intern_str_of(node)
      elsif storage == 6
        if st$ast_field_sym[fbase] == csym
          return __wv_box_int(__node_compact_int(node))
      elsif storage == 7
        if st$ast_field_sym[fbase] == csym
          return __wv_box_int(__node_compact_int(node))
        if st$ast_field_sym[fbase + 1] == csym
          return w_node_compact_int_raw_extern(node)
      elsif storage == 3
        if st$ast_field_sym[fbase] == csym
          return __wv_box_int(__node_offset(node) ## i64)
      return w_ast_sparse_get(node, csym ## i64)
    return w_ast_sparse_get(node, sym)
  if __wv_is_hash?(node)
    return w_hash_get(node, sym)
  0

fn w_ast_set(node, sym, value) (i64, i64, i64) i64
  Tungsten.export!("w_ast_set")
  if node == 0
    return 0
  if __wv_is_node?(node)
    kid = __wv_node_kind(node)
    if kid >= 1 && kid <= 148
      st = WCompilerArenasState.at(__ensure_ast_schemas(__arenas_state()))
      csym = __sym_canonical_fast(sym) ## u64
      storage = st$ast_storage[kid]
      fbase = kid * 6
      if storage == 1 || storage == 2
        fc = st$ast_fc[kid] ## i64
        i = 0 ## i64
        while i < fc
          if st$ast_field_sym[fbase + i] == csym
            fv = w_ast_freeze_if_array(value)
            base = WAstStoreView.at(__ll_ast_store_addr(0))$node_base ## i64
            ptr_store_u64(base, ((__node_offset(node) + (i ## u64)) << 3) ## i64, fv ## u64)
            return fv
          i += 1
      elsif storage == 4 || storage == 3 || storage == 6
        if st$ast_field_sym[fbase] == csym
          return value
      elsif storage == 7
        if st$ast_field_sym[fbase] == csym || st$ast_field_sym[fbase + 1] == csym
          return value
      return w_ast_sparse_set(node, csym ## i64, value)
    return w_ast_sparse_set(node, sym, value)
  if __wv_is_hash?(node)
    w_hash_set(node, sym, value)
  value

fn __ast_child_push(buf_meta, v) (i64, i64) i64
  data = ptr_load_u64(buf_meta) ## i64
  sz = ptr_load_u64(buf_meta, 8) ## i64
  cap = ptr_load_u64(buf_meta, 16) ## i64
  inl = ptr_load_u64(buf_meta, 24) ## i64
  if sz == cap
    ncap = cap << 1
    if data == inl
      nb = malloc(ncap << 3) ## i64
      memcpy(nb, inl, sz << 3)
      data = nb
    else
      data = realloc(data, ncap << 3) ## i64
    ptr_store_u64(buf_meta, data ## u64)
    ptr_store_u64(buf_meta, 16, ncap ## u64)
  ptr_store_u64(data, sz << 3, v ## u64)
  ptr_store_u64(buf_meta, 8, (sz + 1) ## u64)
  0

fn __ast_collect_field(buf_meta, v, node_key_sym) (i64, i64, i64) i64
  if v == 0
    return 0
  if w_is_ast_node_full(v, node_key_sym) != 0
    __ast_child_push(buf_meta, v)
  elsif __wv_is_body?(v)
    blen = __body_len(v) ## i64
    boff = __body_off(v)
    bbase = WAstStoreView.at(__ll_ast_store_addr(0))$body_base ## i64
    j = 0 ## i64
    while j < blen
      elt = ptr_load_u64(bbase, ((boff + (j ## u64)) << 3) ## i64) ## i64
      if w_is_ast_node_full(elt, node_key_sym) != 0
        __ast_child_push(buf_meta, elt)
      j += 1
  elsif __wv_is_array?(v)
    am = WArrayMetaView.at(__wv_arr_ptr(v))
    if am$ebits == 65
      alen = am$size ## i64
      ast_idx = am$start ## i64
      aslots = am$slots ## i64
      j = 0 ## i64
      while j < alen
        elt = ptr_load_u64(aslots, (ast_idx + j) << 3) ## i64
        if w_is_ast_node_full(elt, node_key_sym) != 0
          __ast_child_push(buf_meta, elt)
        j += 1
  0

fn w_ast_children(node) (i64) i64
  Tungsten.export!("w_ast_children")
  st = WCompilerArenasState.at(__ensure_ast_schemas(__arenas_state()))
  empty = st$ast_empty_children ## i64
  if node == 0
    return empty
  nks = st$ast_node_key_sym ## i64
  if __wv_is_node?(node)
    kid = __wv_node_kind(node)
    if kid < 1 || kid > 148
      return empty
    mask = st$ast_mask[kid] ## u64
    if mask == 0
      return empty
    nbase = WAstStoreView.at(__ll_ast_store_addr(0))$node_base ## i64
    noff = __node_offset(node)
    buf_meta = stack_alloc(544)
    inl = buf_meta + 32
    ptr_store_u64(buf_meta, inl ## u64)
    ptr_store_u64(buf_meta, 8, 0)
    ptr_store_u64(buf_meta, 16, 64)
    ptr_store_u64(buf_meta, 24, inl ## u64)
    fi = 0 ## i64
    while mask != 0
      if (mask & 1) != 0
        __ast_collect_field(buf_meta, ptr_load_u64(nbase, ((noff + (fi ## u64)) << 3) ## i64) ## i64, nks)
      mask >>= 1
      fi += 1
    sz = ptr_load_u64(buf_meta, 8) ## i64
    data = ptr_load_u64(buf_meta) ## i64
    if sz == 0
      if data != inl
        free(data)
      return empty
    out = __arr_new_inline_w64(sz)
    memcpy(WArrayMetaView.at(__wv_arr_ptr(out))$slots ## i64, data, sz << 3)
    if data != inl
      free(data)
    return out
  if __wv_is_hash?(node)
    ksym = __sym_canonical_fast(w_hash_get(node, nks)) ## u64
    if ksym == 0
      return empty
    kid = 0 ## i64
    k = 1 ## i64
    while k <= 148
      if st$ast_mask[k] != 0 && st$ast_kind_sym[k] == ksym
        kid = k
        break
      k += 1
    if kid == 0
      return empty
    mask = st$ast_mask[kid] ## u64
    buf_meta = stack_alloc(544)
    inl = buf_meta + 32
    ptr_store_u64(buf_meta, inl ## u64)
    ptr_store_u64(buf_meta, 8, 0)
    ptr_store_u64(buf_meta, 16, 64)
    ptr_store_u64(buf_meta, 24, inl ## u64)
    fi = 0 ## i64
    while mask != 0
      if (mask & 1) != 0
        __ast_collect_field(buf_meta, w_hash_get(node, st$ast_field_sym[kid * 6 + fi] ## i64), nks)
      mask >>= 1
      fi += 1
    sz = ptr_load_u64(buf_meta, 8) ## i64
    data = ptr_load_u64(buf_meta) ## i64
    if sz == 0
      if data != inl
        free(data)
      return empty
    out = __arr_new_inline_w64(sz)
    memcpy(WArrayMetaView.at(__wv_arr_ptr(out))$slots ## i64, data, sz << 3)
    if data != inl
      free(data)
    return out
  empty

fn __lin_map_get_or_put(m_addr, key, is_new_ptr, new_val) (i64, u64, i64, u32) u32
  m = WAstLinMapView.at(m_addr)
  if m$cap == 0 || ((m$count ## i64) + 1) * 10 >= (m$cap ## i64) * 7
    nc = m$cap != 0 ? ((m$cap ## i64) << 1) : 512
    nk = calloc(nc, 8) ## i64
    nv = calloc(nc, 4) ## i64
    nm = (nc - 1) ## u64
    oc = m$cap ## i64
    ok = m$keys ## i64
    ov = m$vals ## i64
    i = 0 ## i64
    while i < oc
      vv = ptr_load_u32(ov, i << 2)
      if vv != 0
        kk = ptr_load_u64(ok, i << 3)
        s = __sparse_hash_u64(kk) & nm
        while ptr_load_u32(nv, (s << 2) ## i64) != 0
          s = (s + 1) & nm
        ptr_store_u64(nk, (s << 3) ## i64, kk)
        ptr_store_u32(nv, (s << 2) ## i64, vv)
      i += 1
    if ok != 0
      free(ok)
      free(ov)
    m$keys = nk ## u64
    m$vals = nv ## u64
    m$cap = nc ## u32
  mask = (m$cap - 1) ## u64
  keys = m$keys ## i64
  vals = m$vals ## i64
  s = __sparse_hash_u64(key) & mask
  while true
    vv = ptr_load_u32(vals, (s << 2) ## i64)
    if vv == 0
      break
    if ptr_load_u64(keys, (s << 3) ## i64) == key
      ptr_store_u32(is_new_ptr, 0)
      return vv - 1
    s = (s + 1) & mask
  ptr_store_u32(is_new_ptr, 1)
  ptr_store_u64(keys, (s << 3) ## i64, key)
  ptr_store_u32(vals, (s << 2) ## i64, new_val + 1)
  m$count = m$count + 1
  new_val

fn w_ast_store_linearize(root) (i64) i64
  Tungsten.export!("w_ast_store_linearize")
  if !__wv_is_node?(root) || ((root ## u64) & 0x1000_0000_0000) != 0
    return root
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  old_ncur = ast$node_cursor ## i64
  if old_ncur <= 2 || ast$node_base == 0
    return root
  st = WCompilerArenasState.at(__ensure_ast_schemas(__arenas_state()))
  root_kid = __wv_node_kind(root)
  if root_kid < 1 || root_kid > 148
    return root
  root_w = st$ast_width[root_kid] ## i64
  root_old_off = __node_offset(root) ## i64
  root_sc = __node_sc(root)
  if root_w == 0 || root_old_off == 0 || root_old_off + root_w > old_ncur
    return root
  node_remap = calloc(old_ncur, 4) ## i64
  old_bcur = ast$body_cursor ## i64
  maps = stack_alloc(64)
  memset(maps, 0, 64)
  body_map = maps
  vis_map = maps + 24
  is_new_p = maps + 48
  new_ncap = ast$node_cap != 0 ? (ast$node_cap ## i64) : 500000
  new_nodes = malloc(new_ncap << 3) ## i64
  new_bcap = ast$body_cap != 0 ? (ast$body_cap ## i64) : 4096
  new_bodies = malloc(new_bcap << 3) ## i64
  ptr_store_u64(new_nodes, 0)
  new_ncur = 1 ## i64
  new_bcur = 0 ## i64
  new_barrs = 0 ## i64
  new_b0 = 0 ## u64
  new_b1 = 0 ## u64
  if ast$bool_node0 != 0
    obo = __node_offset(ast$bool_node0 ## i64) ## i64
    if obo > 0 && obo < old_ncur
      nbo = new_ncur
      new_ncur += 1
      ptr_store_u64(new_nodes, nbo << 3, 1)
      new_b0 = __box_node(39, 0, nbo ## u64) ## u64
      ptr_store_u32(node_remap, obo << 2, nbo ## u32)
  if ast$bool_node1 != 0
    obo = __node_offset(ast$bool_node1 ## i64) ## i64
    if obo > 0 && obo < old_ncur
      nbo = new_ncur
      new_ncur += 1
      ptr_store_u64(new_nodes, nbo << 3, 2)
      new_b1 = __box_node(39, 0, nbo ## u64) ## u64
      ptr_store_u32(node_remap, obo << 2, nbo ## u32)
  span_cap = ast$span_count != 0 ? (ast$span_count ## i64) : 64
  span_len = 0 ## i64
  saved_spans = malloc(span_cap * 16) ## i64
  sp_cap = 64 ## i64
  sp_n = 0 ## i64
  sp_scan = 0 ## i64
  sp_recs = malloc(sp_cap * 24) ## i64
  an_cap = 64 ## i64
  an_n = 0 ## i64
  an_scan = 0 ## i64
  an_recs = malloc(an_cap * 16) ## i64
  ly_cap = 32 ## i64
  ly_n = 0 ## i64
  ly_scan = 0 ## i64
  ly_recs = malloc(ly_cap * 32) ## i64

  new_root_off = new_ncur
  new_ncur += root_w
  ptr_store_u32(node_remap, root_old_off << 2, new_root_off ## u32)
  memcpy(new_nodes + (new_root_off << 3), (ast$node_base ## i64) + (root_old_off << 3), root_w << 3)
  # Record root metadata
  se0 = __span_load_raw(root_old_off ## u32)
  if se0 != 0
    ptr_store_u64(saved_spans, 0, new_root_off ## u64)
    ptr_store_u64(saved_spans, 8, se0)
    span_len = 1 ## i64
  nnv0 = __box_node(root_kid, root_sc, new_root_off ## u64)
  if ast$sparse_count > 0
    ss0 = __sparse_find(root ## u64)
    ri0 = ss0 == 0xFFFF_FFFF ? 0xFFFF_FFFF : ptr_load_u32(ast$sparse_heads ## i64, (ss0 ## i64) << 2)
    while ri0 != 0xFFFF_FFFF
      if sp_n == sp_cap
        sp_cap <<= 1
        sp_recs = realloc(sp_recs, sp_cap * 24) ## i64
      rv0 = WAstSparseRecView.at((ast$sparse_records ## i64) + (ri0 ## i64) * 24)
      ptr_store_u64(sp_recs + sp_n * 24, nnv0 ## u64)
      ptr_store_u64(sp_recs + sp_n * 24, 8, rv0$sym ## u64)
      ptr_store_u64(sp_recs + sp_n * 24, 16, rv0$val)
      sp_n += 1
      ri0 = rv0$next_idx
  if ast$analysis_count > 0
    as0 = __sidecar_find(ast$analysis_keys ## i64, ast$analysis_cap, root ## u64)
    if as0 != 0xFFFF_FFFF
      ptr_store_u64(an_recs, nnv0 ## u64)
      ptr_store_u64(an_recs, 8, ptr_load_u64(ast$analysis_values ## i64, (as0 ## i64) << 3))
      an_n = 1 ## i64
  if ast$layout_count > 0
    ls0 = __sidecar_find(ast$layout_keys ## i64, ast$layout_cap, root ## u64)
    if ls0 != 0xFFFF_FFFF
      lv0 = WAstLayoutValView.at((ast$layout_values ## i64) + (ls0 ## i64) * 24)
      if lv0$present != 0
        ptr_store_u64(ly_recs, nnv0 ## u64)
        memcpy(ly_recs + 8, (ast$layout_values ## i64) + (ls0 ## i64) * 24, 24)
        ly_n = 1 ## i64

  st_cap = 256 ## i64
  st_sp = 1 ## i64
  stack = malloc(st_cap * 24) ## i64
  f0 = WAstLinFrameView.at(stack)
  f0$kind = 0
  f0$dst_off = new_root_off ## u32
  f0$idx = 0
  f0$len = root_w ## u32
  f0$ptr = 0

  while true
    while st_sp > 0
      fr_addr = stack + (st_sp - 1) * 24
      fr = WAstLinFrameView.at(fr_addr)
      if fr$idx >= fr$len
        st_sp -= 1
      else
        cur_idx = fr$idx ## i64
        fr$idx = (cur_idx + 1) ## u32
        fk = fr$kind ## i64
        fdst = fr$dst_off ## i64
        fptr = fr$ptr ## i64
        skip_slot = false
        v = 0 ## i64
        if fk == 0
          v = ptr_load_u64(new_nodes, (fdst + cur_idx) << 3) ## i64
        elsif fk == 1
          v = ptr_load_u64(new_bodies, (fdst + cur_idx) << 3) ## i64
        elsif fk == 2
          am = WArrayMetaView.at(fptr)
          v = ptr_load_u64(am$slots ## i64, ((am$start ## i64) + cur_idx) << 3) ## i64
        elsif fk == 3
          hm = WHashMetaView.at(fptr)
          if ptr_load_u64(hm$keys ## i64, cur_idx << 3) == 4
            skip_slot = true
          else
            v = ptr_load_u64(hm$values ## i64, cur_idx << 3) ## i64
        elsif fk == 4
          v = ptr_load_u64(sp_recs + fdst * 24, 16) ## i64
        elsif fk == 5
          v = ptr_load_u64(an_recs + fdst * 16, 8) ## i64
        else
          lv_rec = WAstLayoutValView.at(ly_recs + fdst * 32 + 8)
          bit = cur_idx == 0 ? 1 : 2
          if ((lv_rec$present ## i64) & bit) == 0
            skip_slot = true
          else
            v = (cur_idx == 0 ? lv_rec$ivar_offsets : lv_rec$ivar_count) ## i64

        if !skip_slot
          if __wv_is_node?(v) && ((v ## u64) & 0x1000_0000_0000) == 0
            kid = __wv_node_kind(v)
            sc = __node_sc(v)
            old_off = __node_offset(v) ## i64
            if kid >= 1 && kid <= 148 && old_off > 0 && old_off < old_ncur
              noff = ptr_load_u32(node_remap, old_off << 2) ## i64
              pushed = 0 ## i64
              if noff == 0
                w = st$ast_width[kid] ## i64
                if new_ncur + w > new_ncap
                  while new_ncap < new_ncur + w
                    new_ncap <<= 1
                  new_nodes = realloc(new_nodes, new_ncap << 3) ## i64
                noff = new_ncur
                new_ncur += w
                ptr_store_u32(node_remap, old_off << 2, noff ## u32)
                memcpy(new_nodes + (noff << 3), (ast$node_base ## i64) + (old_off << 3), w << 3)
                se = __span_load_raw(old_off ## u32)
                if se != 0
                  if span_len == span_cap
                    span_cap <<= 1
                    saved_spans = realloc(saved_spans, span_cap * 16) ## i64
                  ptr_store_u64(saved_spans + span_len * 16, noff ## u64)
                  ptr_store_u64(saved_spans + span_len * 16, 8, se)
                  span_len += 1
                nnv = __box_node(kid, sc, noff ## u64)
                if ast$sparse_count > 0
                  ss = __sparse_find(v ## u64)
                  ri = ss == 0xFFFF_FFFF ? 0xFFFF_FFFF : ptr_load_u32(ast$sparse_heads ## i64, (ss ## i64) << 2)
                  while ri != 0xFFFF_FFFF
                    if sp_n == sp_cap
                      sp_cap <<= 1
                      sp_recs = realloc(sp_recs, sp_cap * 24) ## i64
                    rv = WAstSparseRecView.at((ast$sparse_records ## i64) + (ri ## i64) * 24)
                    ptr_store_u64(sp_recs + sp_n * 24, nnv ## u64)
                    ptr_store_u64(sp_recs + sp_n * 24, 8, rv$sym ## u64)
                    ptr_store_u64(sp_recs + sp_n * 24, 16, rv$val)
                    sp_n += 1
                    ri = rv$next_idx
                if ast$analysis_count > 0
                  as_s = __sidecar_find(ast$analysis_keys ## i64, ast$analysis_cap, v ## u64)
                  if as_s != 0xFFFF_FFFF
                    if an_n == an_cap
                      an_cap <<= 1
                      an_recs = realloc(an_recs, an_cap * 16) ## i64
                    ptr_store_u64(an_recs + an_n * 16, nnv ## u64)
                    ptr_store_u64(an_recs + an_n * 16, 8, ptr_load_u64(ast$analysis_values ## i64, (as_s ## i64) << 3))
                    an_n += 1
                if ast$layout_count > 0
                  ls_s = __sidecar_find(ast$layout_keys ## i64, ast$layout_cap, v ## u64)
                  if ls_s != 0xFFFF_FFFF
                    lv_s = WAstLayoutValView.at((ast$layout_values ## i64) + (ls_s ## i64) * 24)
                    if lv_s$present != 0
                      if ly_n == ly_cap
                        ly_cap <<= 1
                        ly_recs = realloc(ly_recs, ly_cap * 32) ## i64
                      ptr_store_u64(ly_recs + ly_n * 32, nnv ## u64)
                      memcpy(ly_recs + ly_n * 32 + 8, (ast$layout_values ## i64) + (ls_s ## i64) * 24, 24)
                      ly_n += 1
                if st_sp == st_cap
                  st_cap <<= 1
                  stack = realloc(stack, st_cap * 24) ## i64
                nf = WAstLinFrameView.at(stack + st_sp * 24)
                nf$kind = 0
                nf$dst_off = noff ## u32
                nf$idx = 0
                nf$len = w ## u32
                nf$ptr = 0
                st_sp += 1
                pushed = 1 ## i64
              nv_box = __box_node(kid, sc, noff ## u64) ## u64
              if fk == 0
                ptr_store_u64(new_nodes, (fdst + cur_idx) << 3, nv_box)
              elsif fk == 1
                ptr_store_u64(new_bodies, (fdst + cur_idx) << 3, nv_box)
              elsif fk == 2
                am2 = WArrayMetaView.at(__arr_writable(fptr))
                ptr_store_u64(am2$slots ## i64, ((am2$start ## i64) + cur_idx) << 3, nv_box)
              elsif fk == 3
                ptr_store_u64(WHashMetaView.at(fptr)$values ## i64, cur_idx << 3, nv_box)
              elsif fk == 4
                ptr_store_u64(sp_recs + fdst * 24, 16, nv_box)
              elsif fk == 5
                ptr_store_u64(an_recs + fdst * 16, 8, nv_box)
              else
                lv_w = WAstLayoutValView.at(ly_recs + fdst * 32 + 8)
                if cur_idx == 0
                  lv_w$ivar_offsets = nv_box
                else
                  lv_w$ivar_count = nv_box
              _ = pushed
          elsif __wv_is_body?(v)
            blen = __body_len(v) ## i64
            if blen > 0
              old_boff = __body_off(v) ## i64
              if old_boff + blen <= old_bcur
                nboff = __lin_map_get_or_put(body_map, v ## u64, is_new_p, new_bcur ## u32) ## i64
                if ptr_load_u32(is_new_p) != 0
                  if new_bcur + blen > new_bcap
                    while new_bcap < new_bcur + blen
                      new_bcap <<= 1
                    new_bodies = realloc(new_bodies, new_bcap << 3) ## i64
                  new_bcur += blen
                  new_barrs += 1
                  memcpy(new_bodies + (nboff << 3), (ast$body_base ## i64) + (old_boff << 3), blen << 3)
                  if st_sp == st_cap
                    st_cap <<= 1
                    stack = realloc(stack, st_cap * 24) ## i64
                  nf = WAstLinFrameView.at(stack + st_sp * 24)
                  nf$kind = 1
                  nf$dst_off = nboff ## u32
                  nf$idx = 0
                  nf$len = blen ## u32
                  nf$ptr = 0
                  st_sp += 1
                nb_box = __box_body(nboff ## u64, blen ## u64) ## u64
                if fk == 0
                  ptr_store_u64(new_nodes, (fdst + cur_idx) << 3, nb_box)
                elsif fk == 1
                  ptr_store_u64(new_bodies, (fdst + cur_idx) << 3, nb_box)
                elsif fk == 2
                  am2 = WArrayMetaView.at(__arr_writable(fptr))
                  ptr_store_u64(am2$slots ## i64, ((am2$start ## i64) + cur_idx) << 3, nb_box)
                elsif fk == 3
                  ptr_store_u64(WHashMetaView.at(fptr)$values ## i64, cur_idx << 3, nb_box)
                elsif fk == 4
                  ptr_store_u64(sp_recs + fdst * 24, 16, nb_box)
                elsif fk == 5
                  ptr_store_u64(an_recs + fdst * 16, 8, nb_box)
                else
                  lv_w = WAstLayoutValView.at(ly_recs + fdst * 32 + 8)
                  if cur_idx == 0
                    lv_w$ivar_offsets = nb_box
                  else
                    lv_w$ivar_count = nb_box
          elsif __wv_is_array?(v)
            ap = __wv_arr_ptr(v)
            am = WArrayMetaView.at(ap)
            if am$ebits == 65 && am$size > 0
              __lin_map_get_or_put(vis_map, ap ## u64, is_new_p, 0 ## u32)
              if ptr_load_u32(is_new_p) != 0
                if st_sp == st_cap
                  st_cap <<= 1
                  stack = realloc(stack, st_cap * 24) ## i64
                nf = WAstLinFrameView.at(stack + st_sp * 24)
                nf$kind = 2
                nf$dst_off = 0
                nf$idx = 0
                nf$len = am$size ## u32
                nf$ptr = ap ## u64
                st_sp += 1
          elsif __wv_is_hash?(v)
            hp = v & -16
            hm = WHashMetaView.at(hp)
            if hm$count > 0 && hm$used > 0
              __lin_map_get_or_put(vis_map, hp ## u64, is_new_p, 0 ## u32)
              if ptr_load_u32(is_new_p) != 0
                if st_sp == st_cap
                  st_cap <<= 1
                  stack = realloc(stack, st_cap * 24) ## i64
                nf = WAstLinFrameView.at(stack + st_sp * 24)
                nf$kind = 3
                nf$dst_off = 0
                nf$idx = 0
                nf$len = hm$used
                nf$ptr = hp ## u64
                st_sp += 1

    if sp_scan < sp_n
      if st_sp == st_cap
        st_cap <<= 1
        stack = realloc(stack, st_cap * 24) ## i64
      nf = WAstLinFrameView.at(stack + st_sp * 24)
      nf$kind = 4
      nf$dst_off = sp_scan ## u32
      nf$idx = 0
      nf$len = 1
      nf$ptr = 0
      st_sp += 1
      sp_scan += 1
    elsif an_scan < an_n
      if st_sp == st_cap
        st_cap <<= 1
        stack = realloc(stack, st_cap * 24) ## i64
      nf = WAstLinFrameView.at(stack + st_sp * 24)
      nf$kind = 5
      nf$dst_off = an_scan ## u32
      nf$idx = 0
      nf$len = 1
      nf$ptr = 0
      st_sp += 1
      an_scan += 1
    elsif ly_scan < ly_n
      if st_sp == st_cap
        st_cap <<= 1
        stack = realloc(stack, st_cap * 24) ## i64
      nf = WAstLinFrameView.at(stack + st_sp * 24)
      nf$kind = 6
      nf$dst_off = ly_scan ## u32
      nf$idx = 0
      nf$len = 2
      nf$ptr = 0
      st_sp += 1
      ly_scan += 1
    else
      break

  free(stack)
  bm = WAstLinMapView.at(body_map)
  if bm$keys != 0
    free(bm$keys ## i64)
    free(bm$vals ## i64)
  vm = WAstLinMapView.at(vis_map)
  if vm$keys != 0
    free(vm$keys ## i64)
    free(vm$vals ## i64)

  saved_ovf_cnt = ast$span_ovf_count
  saved_ovf = 0 ## i64
  if saved_ovf_cnt > 0
    saved_ovf = malloc((saved_ovf_cnt ## i64) * 16) ## i64
    memcpy(saved_ovf, ast$span_ovf ## i64, (saved_ovf_cnt ## i64) * 16)

  free(ast$node_base ## i64)
  ast$node_base = new_nodes ## u64
  ast$node_cursor = new_ncur ## u32
  ast$node_cap = new_ncap ## u32

  if ast$body_base != 0
    free(ast$body_base ## i64)
  ast$body_base = new_bodies ## u64
  ast$body_cursor = new_bcur ## u32
  ast$body_cap = new_bcap ## u32
  ast$body_count = new_barrs ## u32
  ast$bool_node0 = new_b0
  ast$bool_node1 = new_b1

  __span_reset()
  if saved_ovf_cnt > 0
    memcpy(ast$span_ovf ## i64, saved_ovf, (saved_ovf_cnt ## i64) * 16)
    ast$span_ovf_count = saved_ovf_cnt
    free(saved_ovf)
  i = 0 ## i64
  while i < span_len
    __span_store_raw(ptr_load_u64(saved_spans + i * 16) ## u32, ptr_load_u64(saved_spans + i * 16, 8))
    i += 1
  free(saved_spans)

  w_ast_sparse_reset()
  i = sp_n
  while i > 0
    i -= 1
    w_ast_sparse_set(ptr_load_u64(sp_recs + i * 24) ## i64, ptr_load_u64(sp_recs + i * 24, 8) ## i64, ptr_load_u64(sp_recs + i * 24, 16) ## i64)
  free(sp_recs)
  i = 0 ## i64
  while i < an_n
    w_ast_analysis_set(ptr_load_u64(an_recs + i * 16) ## i64, ptr_load_u64(an_recs + i * 16, 8) ## i64)
    i += 1
  free(an_recs)
  i = 0 ## i64
  while i < ly_n
    nk = ptr_load_u64(ly_recs + i * 32) ## i64
    lv_r = WAstLayoutValView.at(ly_recs + i * 32 + 8)
    if (lv_r$present & 1) != 0
      w_ast_ivar_offsets_set(nk, lv_r$ivar_offsets ## i64)
    if (lv_r$present & 2) != 0
      w_ast_ivar_count_set(nk, lv_r$ivar_count ## i64)
    i += 1
  free(ly_recs)
  free(node_remap)
  __box_node(root_kid, root_sc, new_root_off ## u64)

# ---- Packed WIRE Instruction & Sequence Arena ----

fn __box_wire(kind, off) (i64, u64) i64
  Tungsten.alwaysinline!
  (0xFFFE_7040_0000_0000 | (((kind ## u64) & 0x1FF) << 29) | (off & 0x1FFF_FFFF)) ## i64

fn __wire_kind(v) (i64) i64
  Tungsten.alwaysinline!
  (((v ## u64) >> 29) & 0x1FF) ## i64

fn __wire_off(v) (i64) u64
  Tungsten.alwaysinline!
  (v ## u64) & 0x1FFF_FFFF

fn __wire_packed_hdr(fc, ec, ecap, has_ovf) (u64, u64, u64, bool) u64
  Tungsten.alwaysinline!
  ov = has_ovf ? 0x4000_0000_0000_0000 : (0 ## u64)
  0x8000_0000_0000_0000 | ov | ((ecap & 0xFFFF) << 32) | ((fc & 0xFFFF) << 16) | (ec & 0xFFFF)

fn __wire_arena_grow_slow(wa_addr, req) (i64, u64) i64
  Tungsten.cold!
  Tungsten.noinline!
  wa = WWireArenaView.at(wa_addr)
  ncap = wa$cap != 0 ? ((wa$cap ## u64) << 1) : (262144 ## u64)
  while ncap < req
    ncap <<= 1
  nb = realloc(wa$base ## i64, (ncap << 3) ## i64) ## u64
  wa$base = nb
  wa$cap = ncap ## u32
  0

fn __wire_arena_alloc_words(words) (u64) u64
  Tungsten.inline!
  wa_addr = __ll_wire_arena_addr(0)
  wa = WWireArenaView.at(wa_addr)
  cur = wa$cursor ## u64
  if cur == 0
    cur = 1 ## i64
    wa$cursor = 1
  req = cur + words
  if req > 0x1FFF_FFFF
    w_raise_cstr_msg("RuntimeError: w_wire_alloc: 29-bit arena offset exhausted")
  if req > (wa$cap ## u64)
    __wire_arena_grow_slow(wa_addr, req)
  wa$cursor = req ## u32
  cur

fn __wire_ovf_count_for(st_addr, off) (i64, u32) u32
  st = WCompilerArenasState.at(st_addr)
  nodes = st$wire_ovf_nodes ## i64
  n = 0 ## u32
  idx = st$wire_ovf_buckets[(off & 1023) ## i64]
  while idx != 0
    nd = WWireOvfNodeView.at(nodes + ((idx - 1) ## i64) * 24)
    if nd$off == off
      n += 1
    idx = nd$next_idx
  n

fn __wire_ovf_load(st_addr, off, sym, missing_val) (i64, u32, i64, i64) i64
  st = WCompilerArenasState.at(st_addr)
  nodes = st$wire_ovf_nodes ## i64
  su = sym ## u64
  idx = st$wire_ovf_buckets[(off & 1023) ## i64]
  while idx != 0
    nd = WWireOvfNodeView.at(nodes + ((idx - 1) ## i64) * 24)
    if nd$off == off && nd$sym == su
      return nd$val ## i64
    idx = nd$next_idx
  missing_val

fn __wire_ovf_store(st_addr, off, sym, val) (i64, u32, i64, i64) i64
  st = WCompilerArenasState.at(st_addr)
  b = (off & 1023) ## i64
  nodes = st$wire_ovf_nodes ## i64
  su = sym ## u64
  tail = 0 ## u32
  idx = st$wire_ovf_buckets[b]
  while idx != 0
    nd = WWireOvfNodeView.at(nodes + ((idx - 1) ## i64) * 24)
    if nd$off == off && nd$sym == su
      nd$val = val ## u64
      return 0
    tail = idx
    idx = nd$next_idx
  if st$wire_ovf_count == st$wire_ovf_cap
    ncap = st$wire_ovf_cap != 0 ? ((st$wire_ovf_cap ## i64) << 1) : 256
    nodes = realloc(nodes, ncap * 24) ## i64
    st$wire_ovf_nodes = nodes ## u64
    st$wire_ovf_cap = ncap ## u32
  new_id = st$wire_ovf_count + 1
  st$wire_ovf_count = new_id
  nd = WWireOvfNodeView.at(nodes + ((new_id - 1) ## i64) * 24)
  nd$off = off
  nd$next_idx = 0
  nd$sym = su
  nd$val = val ## u64
  if tail == 0
    st$wire_ovf_buckets[b] = new_id
  else
    WWireOvfNodeView.at(nodes + ((tail - 1) ## i64) * 24)$next_idx = new_id
  0

fn __wire_ovf_nth(st_addr, off, nth) (i64, u32, u32) i64
  st = WCompilerArenasState.at(st_addr)
  nodes = st$wire_ovf_nodes ## i64
  cur = 0 ## u32
  idx = st$wire_ovf_buckets[(off & 1023) ## i64]
  while idx != 0
    addr = nodes + ((idx - 1) ## i64) * 24
    nd = WWireOvfNodeView.at(addr)
    if nd$off == off
      if cur == nth
        return addr
      cur += 1
    idx = nd$next_idx
  0

fn __wire_ovf_reset(st_addr, keep_cursor) (i64, u32) i64
  st = WCompilerArenasState.at(st_addr)
  if st$wire_ovf_count == 0
    return 0
  bi = 0 ## i64
  while bi < 1024
    st$wire_ovf_buckets[bi] = 0
    bi += 1
  if keep_cursor <= 1
    st$wire_ovf_count = 0
    return 0
  nodes = st$wire_ovf_nodes ## i64
  cnt = st$wire_ovf_count ## i64
  w = 0 ## u32
  i = 0 ## i64
  while i < cnt
    src = WWireOvfNodeView.at(nodes + i * 24)
    if src$off < keep_cursor
      o = src$off
      sy = src$sym
      vl = src$val
      w += 1
      dst = WWireOvfNodeView.at(nodes + ((w - 1) ## i64) * 24)
      dst$off = o
      dst$next_idx = 0
      dst$sym = sy
      dst$val = vl
      b = (o & 1023) ## i64
      cur = st$wire_ovf_buckets[b]
      if cur == 0
        st$wire_ovf_buckets[b] = w
      else
        while WWireOvfNodeView.at(nodes + ((cur - 1) ## i64) * 24)$next_idx != 0
          cur = WWireOvfNodeView.at(nodes + ((cur - 1) ## i64) * 24)$next_idx
        WWireOvfNodeView.at(nodes + ((cur - 1) ## i64) * 24)$next_idx = w
    i += 1
  st$wire_ovf_count = w
  0

fn w_wire_alloc_reserve(kind, field_count, spare_fields) (i64, i64, i64) i64
  Tungsten.export!("w_wire_alloc_reserve")
  if kind <= 0 || kind > 511 || kind == 267 || field_count < 0 || field_count > 1024 || spare_fields < 0 || spare_fields > 1024
    w_raise_cstr_msg("RuntimeError: w_wire_alloc: invalid kind or field count")
  cap = (field_count + spare_fields) ## u64
  if cap < 2
    cap = 2 ## i64
  off = __wire_arena_alloc_words(1 + (cap << 1))
  base = WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64
  ptr_store_u64(base, (off << 3) ## i64, cap << 32)
  __box_wire(kind, off)

fn w_wire_alloc(kind, field_count) (i64, i64) i64
  Tungsten.export!("w_wire_alloc")
  w_wire_alloc_reserve(kind, field_count, 6)

fn __wire_packed_alloc_raw(fc, ecap) (u64, u64) u64
  Tungsten.inline!
  __ensure_wire_schemas(__arenas_state())
  off = __wire_arena_alloc_words(1 + fc + (ecap << 1))
  base = WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64
  ptr_store_u64(base, (off << 3) ## i64, __wire_packed_hdr(fc, 0, ecap, false))
  off

fn __wire_packed_alloc_begin(kind, fc) (i64, u64) u64
  Tungsten.inline!
  st = WCompilerArenasState.at(__ensure_wire_schemas(__arenas_state()))
  if kind <= 0 || kind >= 275
    w_raise_cstr_msg("RuntimeError: w_wire_packed: invalid kind")
  meta = st$wire_meta[kind]
  if ((meta >> 24) & 0xFF) == 0 || (meta & 0xFF) != fc
    w_raise_cstr_msg("RuntimeError: w_wire_packed: schema field count mismatch")
  ecap = (meta >> 8) & 0xFF
  off = __wire_arena_alloc_words(1 + fc + (ecap << 1))
  base = WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64
  ptr_store_u64(base, (off << 3) ## i64, __wire_packed_hdr(fc, 0, ecap, false))
  off

fn w_wire_packed_0(kind) (i64) i64
  Tungsten.export!("w_wire_packed_0")
  off = __wire_packed_alloc_begin(kind, 0)
  __box_wire(kind, off)

fn w_wire_packed_1(kind, v0) (i64, i64) i64
  Tungsten.export!("w_wire_packed_1")
  off = __wire_packed_alloc_begin(kind, 1)
  base = WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64
  ptr_store_u64(base, ((off + 1) << 3) ## i64, v0 ## u64)
  __box_wire(kind, off)

fn w_wire_packed_2(kind, v0, v1) (i64, i64, i64) i64
  Tungsten.export!("w_wire_packed_2")
  off = __wire_packed_alloc_begin(kind, 2)
  dst = (WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64) + (((off + 1) << 3) ## i64)
  ptr_store_u64(dst, 0, v0 ## u64)
  ptr_store_u64(dst, 8, v1 ## u64)
  __box_wire(kind, off)

fn w_wire_packed_3(kind, v0, v1, v2) (i64, i64, i64, i64) i64
  Tungsten.export!("w_wire_packed_3")
  off = __wire_packed_alloc_begin(kind, 3)
  dst = (WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64) + (((off + 1) << 3) ## i64)
  ptr_store_u64(dst, 0, v0 ## u64)
  ptr_store_u64(dst, 8, v1 ## u64)
  ptr_store_u64(dst, 16, v2 ## u64)
  __box_wire(kind, off)

fn w_wire_packed_4(kind, v0, v1, v2, v3) (i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_wire_packed_4")
  off = __wire_packed_alloc_begin(kind, 4)
  dst = (WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64) + (((off + 1) << 3) ## i64)
  ptr_store_u64(dst, 0, v0 ## u64)
  ptr_store_u64(dst, 8, v1 ## u64)
  ptr_store_u64(dst, 16, v2 ## u64)
  ptr_store_u64(dst, 24, v3 ## u64)
  __box_wire(kind, off)

fn w_wire_packed_5(kind, v0, v1, v2, v3, v4) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_wire_packed_5")
  off = __wire_packed_alloc_begin(kind, 5)
  dst = (WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64) + (((off + 1) << 3) ## i64)
  ptr_store_u64(dst, 0, v0 ## u64)
  ptr_store_u64(dst, 8, v1 ## u64)
  ptr_store_u64(dst, 16, v2 ## u64)
  ptr_store_u64(dst, 24, v3 ## u64)
  ptr_store_u64(dst, 32, v4 ## u64)
  __box_wire(kind, off)

fn w_wire_packed_6(kind, v0, v1, v2, v3, v4, v5) (i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_wire_packed_6")
  off = __wire_packed_alloc_begin(kind, 6)
  dst = (WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64) + (((off + 1) << 3) ## i64)
  ptr_store_u64(dst, 0, v0 ## u64)
  ptr_store_u64(dst, 8, v1 ## u64)
  ptr_store_u64(dst, 16, v2 ## u64)
  ptr_store_u64(dst, 24, v3 ## u64)
  ptr_store_u64(dst, 32, v4 ## u64)
  ptr_store_u64(dst, 40, v5 ## u64)
  __box_wire(kind, off)

fn w_wire_packed_7(kind, v0, v1, v2, v3, v4, v5, v6) (i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_wire_packed_7")
  off = __wire_packed_alloc_begin(kind, 7)
  dst = (WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64) + (((off + 1) << 3) ## i64)
  ptr_store_u64(dst, 0, v0 ## u64)
  ptr_store_u64(dst, 8, v1 ## u64)
  ptr_store_u64(dst, 16, v2 ## u64)
  ptr_store_u64(dst, 24, v3 ## u64)
  ptr_store_u64(dst, 32, v4 ## u64)
  ptr_store_u64(dst, 40, v5 ## u64)
  ptr_store_u64(dst, 48, v6 ## u64)
  __box_wire(kind, off)

fn w_wire_packed_8(kind, v0, v1, v2, v3, v4, v5, v6, v7) (i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_wire_packed_8")
  off = __wire_packed_alloc_begin(kind, 8)
  dst = (WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64) + (((off + 1) << 3) ## i64)
  ptr_store_u64(dst, 0, v0 ## u64)
  ptr_store_u64(dst, 8, v1 ## u64)
  ptr_store_u64(dst, 16, v2 ## u64)
  ptr_store_u64(dst, 24, v3 ## u64)
  ptr_store_u64(dst, 32, v4 ## u64)
  ptr_store_u64(dst, 40, v5 ## u64)
  ptr_store_u64(dst, 48, v6 ## u64)
  ptr_store_u64(dst, 56, v7 ## u64)
  __box_wire(kind, off)

fn w_wire_packed_9(kind, v0, v1, v2, v3, v4, v5, v6, v7, v8) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_wire_packed_9")
  off = __wire_packed_alloc_begin(kind, 9)
  dst = (WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64) + (((off + 1) << 3) ## i64)
  ptr_store_u64(dst, 0, v0 ## u64)
  ptr_store_u64(dst, 8, v1 ## u64)
  ptr_store_u64(dst, 16, v2 ## u64)
  ptr_store_u64(dst, 24, v3 ## u64)
  ptr_store_u64(dst, 32, v4 ## u64)
  ptr_store_u64(dst, 40, v5 ## u64)
  ptr_store_u64(dst, 48, v6 ## u64)
  ptr_store_u64(dst, 56, v7 ## u64)
  ptr_store_u64(dst, 64, v8 ## u64)
  __box_wire(kind, off)

fn w_wire_packed_14(kind, v0, v1, v2, v3, v4, v5, v6, v7, v8, v9, v10, v11, v12, v13) (i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_wire_packed_14")
  off = __wire_packed_alloc_begin(kind, 14)
  dst = (WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64) + (((off + 1) << 3) ## i64)
  ptr_store_u64(dst, 0, v0 ## u64)
  ptr_store_u64(dst, 8, v1 ## u64)
  ptr_store_u64(dst, 16, v2 ## u64)
  ptr_store_u64(dst, 24, v3 ## u64)
  ptr_store_u64(dst, 32, v4 ## u64)
  ptr_store_u64(dst, 40, v5 ## u64)
  ptr_store_u64(dst, 48, v6 ## u64)
  ptr_store_u64(dst, 56, v7 ## u64)
  ptr_store_u64(dst, 64, v8 ## u64)
  ptr_store_u64(dst, 72, v9 ## u64)
  ptr_store_u64(dst, 80, v10 ## u64)
  ptr_store_u64(dst, 88, v11 ## u64)
  ptr_store_u64(dst, 96, v12 ## u64)
  ptr_store_u64(dst, 104, v13 ## u64)
  __box_wire(kind, off)

fn w_wire_func_push_inst(f, inst) (i64, i64) i64
  Tungsten.export!("w_wire_func_push_inst")
  Tungsten.inline!
  wa = WWireArenaView.at(__ll_wire_arena_addr(0))
  cur = wa$cursor ## u64
  base = wa$base ## i64
  if __wv_is_wire?(f) && __wire_kind(f) == 265
    f_off = __wire_off(f)
    if f_off > 0 && f_off + 15 <= cur
      blocks_v = ptr_load_u64(base, ((f_off + 14) << 3) ## i64) ## i64
      if __wv_is_array?(blocks_v)
        ba = WArrayMetaView.at(__wv_arr_ptr(blocks_v))
        if ba$size > 0
          blk = ptr_load_u64(ba$slots ## i64, ((ba$start + ba$size - 1) ## i64) << 3) ## i64
          if __wv_is_wire?(blk) && __wire_kind(blk) == 266
            b_off = __wire_off(blk)
            if b_off > 0 && b_off + 5 <= cur
              instrs_v = ptr_load_u64(base, ((b_off + 4) << 3) ## i64) ## i64
              if __wv_is_array?(instrs_v)
                ia = WArrayMetaView.at(__wv_arr_ptr(instrs_v))
                if ia$ebits == 65 && (ia$flags & 2) != 0 && (ia$start + ia$size) < ia$cap
                  pos = (ia$start + ia$size) ## i64
                  ptr_store_u64(ia$slots ## i64, pos << 3, inst ## u64)
                  ia$size = ia$size + 1
                  return instrs_v
                return w_array_push(instrs_v, inst)
  blocks_v = w_wire_field_load(f, (wvalue_bits(:blocks) ## i64))
  ba = WArrayMetaView.at(__wv_arr_ptr(blocks_v))
  blk = ptr_load_u64(ba$slots ## i64, ((ba$start + ba$size - 1) ## i64) << 3) ## i64
  instrs_v = w_wire_field_load(blk, (wvalue_bits(:instructions) ## i64))
  w_array_push(instrs_v, inst)

fn w_wire_slot_load(wire, index) (i64, i64) i64
  Tungsten.export!("w_wire_slot_load")
  Tungsten.alwaysinline!
  wa = WWireArenaView.at(__ll_wire_arena_addr(0))
  off = __wire_off(wire)
  if !__wv_is_wire?(wire) || __wv_is_wire_seq?(wire) || off == 0 || off >= (wa$cursor ## u64)
    w_raise_cstr_msg("RuntimeError: w_wire_slot_load: invalid WIRE handle")
  rec = (wa$base ## i64) + ((off << 3) ## i64)
  hdr = ptr_load_u64(rec)
  idx_u = index ## u64
  if (hdr & ((1 ## u64) << 63)) != 0
    fc = (hdr >> 16) & 0xFFFF
    return idx_u < fc ? (ptr_load_u64(rec, ((1 + idx_u) << 3) ## i64) ## i64) : 0
  cnt = hdr & 0xFFFF_FFFF
  idx_u < cnt ? (ptr_load_u64(rec, ((2 + (idx_u << 1)) << 3) ## i64) ## i64) : 0

fn __wire_cache_idx(kind, sym) (u64, u64) i64
  Tungsten.alwaysinline!
  (((kind * 2654435761) ^ sym ^ (sym >> 32)) & 4095) ## i64

fn __wire_cache_pack(kind, index, sym) (u64, u64, u64) u64
  Tungsten.alwaysinline!
  (kind & 0xFFFF) | ((index & 0xFFFF) << 16) | (((sym ^ (sym >> 20)) & 0xFFFF_FFFF) << 32)

fn __wire_fixed_record_new(kind, fc, spare, field_symbols, vals_ptr) (i64, i64, i64, i64, i64) i64
  if !__wv_is_array?(field_symbols)
    w_raise_cstr_msg("RuntimeError: WIRE fixed record schema is not an Array")
  fa = WArrayMetaView.at(__wv_arr_ptr(field_symbols))
  if fa$ebits != 65 || (fa$size ## i64) != fc
    w_raise_cstr_msg("RuntimeError: WIRE fixed record schema has the wrong field count")
  wire = w_wire_alloc_reserve(kind, fc, spare)
  off = __wire_off(wire)
  base = WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64
  cap = ptr_load_u64(base, (off << 3) ## i64) >> 32
  syms_p = (fa$slots ## i64) + ((fa$start ## i64) << 3)
  dst = base + (((off + 1) << 3) ## i64)
  i = 0 ## i64
  while i < fc
    sy = ptr_load_u64(syms_p, i << 3) ## i64
    if !__wv_is_symbol?(sy)
      w_raise_cstr_msg("RuntimeError: WIRE fixed record field is not a Symbol")
    ptr_store_u64(dst, (i << 4), sy ## u64)
    ptr_store_u64(dst, (i << 4) + 8, ptr_load_u64(vals_ptr, i << 3))
    i += 1
  if fc > 4
    st = WCompilerArenasState.at(__arenas_state())
    ku = kind ## u64
    s0 = ptr_load_u64(syms_p)
    c0 = st$wire_field_cache[__wire_cache_idx(ku, s0)]
    if (c0 & 0xFFFF) != (ku & 0xFFFF) || (c0 >> 32) != ((s0 ^ (s0 >> 20)) & 0xFFFF_FFFF)
      i = 0 ## i64
      while i < fc
        sy = ptr_load_u64(syms_p, i << 3)
        st$wire_field_cache[__wire_cache_idx(ku, sy)] = __wire_cache_pack(ku, i ## u64, sy)
        i += 1
  ptr_store_u64(base, (off << 3) ## i64, (cap << 32) | (fc ## u64))
  wire

fn w_wire_function_record_new(field_symbols, name, params, return_type, is_toplevel, extra_params) (i64, i64, i64, i64, i64, i64) i64
  Tungsten.export!("w_wire_function_record_new")
  fscope = __arr_new_inline_w64(1)
  ptr_store_u64(WArrayMetaView.at(__wv_arr_ptr(fscope))$slots ## i64, 0)
  vals = stack_alloc(200)
  z = 0xFFFA_0000_0000_0000 ## u64
  ptr_store_u64(vals, 0, name ## u64)
  ptr_store_u64(vals, 8, name ## u64)
  ptr_store_u64(vals, 16, params ## u64)
  ptr_store_u64(vals, 24, extra_params ## u64)
  ptr_store_u64(vals, 32, return_type ## u64)
  ptr_store_u64(vals, 40, is_toplevel ## u64)
  ptr_store_u64(vals, 48, w_array_new_empty() ## u64)
  ptr_store_u64(vals, 56, w_hash_new() ## u64)
  ptr_store_u64(vals, 64, w_hash_new() ## u64)
  ptr_store_u64(vals, 72, z)
  ptr_store_u64(vals, 80, z)
  ptr_store_u64(vals, 88, z)
  ptr_store_u64(vals, 96, z)
  ptr_store_u64(vals, 104, w_array_new_empty() ## u64)
  ptr_store_u64(vals, 112, z)
  ptr_store_u64(vals, 120, w_array_new_empty() ## u64)
  ptr_store_u64(vals, 128, w_array_new_empty() ## u64)
  ptr_store_u64(vals, 136, fscope ## u64)
  ptr_store_u64(vals, 144, w_hash_new() ## u64)
  ptr_store_u64(vals, 152, w_array_new_empty() ## u64)
  ptr_store_u64(vals, 160, w_hash_new() ## u64)
  ptr_store_u64(vals, 168, 1)
  ptr_store_u64(vals, 176, 1)
  ptr_store_u64(vals, 184, 0)
  ptr_store_u64(vals, 192, 0)
  __wire_fixed_record_new(265, 25, 96, field_symbols, vals)

fn w_wire_block_record_new(field_symbols, label) (i64, i64) i64
  Tungsten.export!("w_wire_block_record_new")
  vals = stack_alloc(16)
  ptr_store_u64(vals, 0, label ## u64)
  ptr_store_u64(vals, 8, w_array_new_empty() ## u64)
  __wire_fixed_record_new(266, 2, 16, field_symbols, vals)

fn __content_temp_ordinal(name) (i64) i64
  if !__wv_is_string?(name)
    return -1
  scratch = stack_alloc(16)
  len = __str_bytes_view(name, scratch)
  p = ptr_load_u64(scratch) ## i64
  if len < 3 || raw_load_u8(p, 0) != 37 || raw_load_u8(p, 1) != 116
    return -1
  val = 0 ## u64
  i = 2 ## i64
  while i < len
    d = (raw_load_u8(p, i) ## i64) - 48
    if d < 0 || d > 9 || val > 214748364
      return -1
    val = val * 10 + (d ## u64)
    if val > 0x7FFF_FFFF
      return -1
    i += 1
  val ## i64

fn w_content_temp_map_new(temp_count_v, next_index_v) (i64, i64) i64
  Tungsten.export!("w_content_temp_map_new")
  tc = __wv_as_int(temp_count_v)
  ni = __wv_as_int(next_index_v)
  if tc < 0 || tc > 0x7FFF_FFFF || ni < 0 || ni > 0x7FFF_FFFF
    w_raise_cstr_msg("RuntimeError: content temp map: invalid size")
  state = __arr_new_inline_w64(3)
  slots = WArrayMetaView.at(__wv_arr_ptr(state))$slots ## i64
  dense = __arr_new_inline_w64(tc)
  if tc > 0
    memset(WArrayMetaView.at(__wv_arr_ptr(dense))$slots ## i64, 0, tc << 3)
  ptr_store_u64(slots, 0, dense ## u64)
  ptr_store_u64(slots, 8, w_hash_new() ## u64)
  ptr_store_u64(slots, 16, __wv_box_int(ni) ## u64)
  state

fn w_content_temp_map_seed(state, name, index_v) (i64, i64, i64) i64
  Tungsten.export!("w_content_temp_map_seed")
  slots = WArrayMetaView.at(__wv_arr_ptr(state))$slots ## i64
  dense_am = WArrayMetaView.at(__wv_arr_ptr(ptr_load_u64(slots, 0) ## i64))
  ord = __content_temp_ordinal(name)
  boxed = __wv_box_int(__wv_as_int(index_v))
  if ord >= 0 && ord < (dense_am$size ## i64)
    ptr_store_u64(dense_am$slots ## i64, ord << 3, boxed ## u64)
  else
    w_hash_set(ptr_load_u64(slots, 8) ## i64, name, boxed)
  0

fn w_content_temp_norm(name, state) (i64, i64) i64
  Tungsten.export!("w_content_temp_norm")
  slots = WArrayMetaView.at(__wv_arr_ptr(state))$slots ## i64
  dense_am = WArrayMetaView.at(__wv_arr_ptr(ptr_load_u64(slots, 0) ## i64))
  ord = __content_temp_ordinal(name)
  existing = 0 ## i64
  if ord >= 0 && ord < (dense_am$size ## i64)
    existing = ptr_load_u64(dense_am$slots ## i64, ord << 3) ## i64
  else
    existing = w_hash_get(ptr_load_u64(slots, 8) ## i64, name)
  if existing != 0
    return existing
  nxt = __wv_as_int(ptr_load_u64(slots, 16) ## i64)
  boxed = __wv_box_int(nxt)
  if ord >= 0 && ord < (dense_am$size ## i64)
    ptr_store_u64(dense_am$slots ## i64, ord << 3, boxed ## u64)
  else
    w_hash_set(ptr_load_u64(slots, 8) ## i64, name, boxed)
  ptr_store_u64(slots, 16, __wv_box_int(nxt + 1) ## u64)
  boxed

fn __wire_checked_off(wire) (i64) u64
  Tungsten.inline!
  if !__wv_is_wire?(wire) || __wv_is_wire_seq?(wire)
    w_raise_cstr_msg("RuntimeError: WIRE field access: value is not a WIRE record handle")
  wa = WWireArenaView.at(__ll_wire_arena_addr(0))
  off = __wire_off(wire)
  cur = wa$cursor ## u64
  if off == 0 || off >= cur
    w_raise_cstr_msg("RuntimeError: WIRE field access: handle is outside the active generation")
  hdr = ptr_load_u64(wa$base ## i64, (off << 3) ## i64)
  if (hdr & ((1 ## u64) << 63)) != 0
    fc = (hdr >> 16) & 0xFFFF
    ecap = (hdr >> 32) & 0xFFFF
    if off + 1 + fc + (ecap << 1) > cur
      w_raise_cstr_msg("RuntimeError: WIRE field access: corrupt packed record bounds")
    return off
  cap = hdr >> 32
  if off + 1 + (cap << 1) > cur
    w_raise_cstr_msg("RuntimeError: WIRE field access: corrupt record bounds")
  off

fn __wire_seq_alloc(count) (u64) i64
  if count == 0
    return __box_wire(267, 0)
  off = __wire_arena_alloc_words(1 + count)
  base = WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64
  ptr_store_u64(base, (off << 3) ## i64, (count << 32) | count)
  __box_wire(267, off)

fn __wire_seq_checked_off(seq) (i64) u64
  Tungsten.inline!
  if !__wv_is_wire_seq?(seq)
    w_raise_cstr_msg("RuntimeError: WIRE sequence access: value is not a sequence handle")
  off = __wire_off(seq)
  if off == 0
    return 0
  wa = WWireArenaView.at(__ll_wire_arena_addr(0))
  cur = wa$cursor ## u64
  if off >= cur
    w_raise_cstr_msg("RuntimeError: WIRE sequence access: handle is outside the active generation")
  hdr = ptr_load_u64(wa$base ## i64, (off << 3) ## i64)
  cnt = hdr & 0xFFFF_FFFF
  cap = hdr >> 32
  if cnt > cap || off + 1 + cap > cur
    w_raise_cstr_msg("RuntimeError: WIRE sequence access: corrupt sequence bounds")
  off

fn w_wire_sequence_from_array(value) (i64) i64
  Tungsten.export!("w_wire_sequence_from_array")
  if value == 0 || __wv_is_wire_seq?(value)
    return value
  if !__wv_is_array?(value)
    w_raise_cstr_msg("RuntimeError: w_wire_sequence_from_array: expected a WValue Array")
  am = WArrayMetaView.at(__wv_arr_ptr(value))
  if am$ebits != 65 || am$size < 0
    w_raise_cstr_msg("RuntimeError: w_wire_sequence_from_array: expected a polymorphic Array")
  cnt = am$size ## u64
  seq = __wire_seq_alloc(cnt)
  if cnt > 0
    off = __wire_off(seq)
    base = WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64
    memcpy(base + (((off + 1) << 3) ## i64), (am$slots ## i64) + ((am$start ## i64) << 3), (cnt << 3) ## i64)
  seq

fn w_wire_sequence_size(sequence) (i64) i64
  Tungsten.export!("w_wire_sequence_size")
  Tungsten.alwaysinline!
  off = __wire_seq_checked_off(sequence)
  if off == 0
    return 0
  base = WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64
  (ptr_load_u64(base, (off << 3) ## i64) & 0xFFFF_FFFF) ## i64

fn w_wire_sequence_get(sequence, index) (i64, i64) i64
  Tungsten.export!("w_wire_sequence_get")
  Tungsten.alwaysinline!
  off = __wire_seq_checked_off(sequence)
  if off == 0
    return 0
  base = WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64
  cnt = (ptr_load_u64(base, (off << 3) ## i64) & 0xFFFF_FFFF) ## i64
  idx = index < 0 ? (index + cnt) : index
  if idx < 0 || idx >= cnt
    return 0
  ptr_load_u64(base, ((off + 1 + (idx ## u64)) << 3) ## i64) ## i64

fn w_wire_sequence_set(sequence, index, value) (i64, i64, i64) i64
  Tungsten.export!("w_wire_sequence_set")
  Tungsten.alwaysinline!
  off = __wire_seq_checked_off(sequence)
  base = WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64
  cnt = off == 0 ? 0 : ((ptr_load_u64(base, (off << 3) ## i64) & 0xFFFF_FFFF) ## i64)
  idx = index < 0 ? (index + cnt) : index
  if idx < 0 || idx >= cnt
    w_raise_cstr_msg("RuntimeError: w_wire_sequence_set: index exceeds sequence bounds")
  ptr_store_u64(base, ((off + 1 + (idx ## u64)) << 3) ## i64, value ## u64)
  value

fn __wire_seq_field_sym?(sym) (i64) bool
  Tungsten.alwaysinline!
  cs = __sym_canonical_fast(sym)
  cs == (wvalue_bits(:s) ## i64) || cs == (wvalue_bits(:args) ## i64) || cs == (wvalue_bits(:cases) ## i64) || cs == (wvalue_bits(:fields) ## i64) || cs == (wvalue_bits(:incoming) ## i64) || cs == (wvalue_bits(:arg_types) ## i64)

fn __wire_canonical_val(wire, sym, value) (i64, i64, i64) i64
  Tungsten.alwaysinline!
  if __wire_kind(wire) < 264 && __wv_is_array?(value) && __wire_seq_field_sym?(sym)
    return w_wire_sequence_from_array(value)
  value

fn w_wire_field_store_at(wire, index, sym, value) (i64, i64, i64, i64) i64
  Tungsten.export!("w_wire_field_store_at")
  off = __wire_checked_off(wire)
  wa = WWireArenaView.at(__ll_wire_arena_addr(0))
  hdr = ptr_load_u64(wa$base ## i64, (off << 3) ## i64)
  if (hdr & ((1 ## u64) << 63)) != 0
    fc = ((hdr >> 16) & 0xFFFF) ## i64
    if index >= 0 && index < fc
      cv = __wire_canonical_val(wire, sym, value)
      ptr_store_u64(wa$base ## i64, ((off + 1 + (index ## u64)) << 3) ## i64, cv ## u64)
      return wire
    w_wire_field_store(wire, sym, value)
    return wire
  cap = (hdr >> 32) ## i64
  if index < 0 || index >= cap
    w_raise_cstr_msg("RuntimeError: w_wire_field_store_at: index exceeds record capacity")
  cv = __wire_canonical_val(wire, sym, value)
  base = wa$base ## i64
  idx_u = index ## u64
  ptr_store_u64(base, ((off + 1 + (idx_u << 1)) << 3) ## i64, sym ## u64)
  ptr_store_u64(base, ((off + 2 + (idx_u << 1)) << 3) ## i64, cv ## u64)
  cnt = hdr & 0xFFFF_FFFF
  if idx_u >= cnt
    ptr_store_u64(base, (off << 3) ## i64, ((cap ## u64) << 32) | (idx_u + 1))
  if index >= 4
    st = WCompilerArenasState.at(__arenas_state())
    ku = __wire_kind(wire) ## u64
    su = sym ## u64
    st$wire_field_cache[__wire_cache_idx(ku, su)] = __wire_cache_pack(ku, idx_u, su)
  wire

fn __wire_field_load_impl(wire, sym, missing_val) (i64, i64, i64) i64
  Tungsten.inline!
  wa = WWireArenaView.at(__ll_wire_arena_addr(0))
  cur = wa$cursor ## u64
  off = __wire_off(wire)
  if !__wv_is_wire?(wire) || __wv_is_wire_seq?(wire) || off == 0 || off >= cur
    __wire_checked_off(wire)
    return 0
  rec = (wa$base ## i64) + ((off << 3) ## i64)
  hdr = ptr_load_u64(rec)
  su = __sym_canonical_fast(sym) ## u64
  if (hdr & ((1 ## u64) << 63)) != 0
    fc = (hdr >> 16) & 0xFFFF
    ec = hdr & 0xFFFF
    kind = __wire_kind(wire)
    st_addr = __ensure_wire_schemas(__arenas_state())
    st = WCompilerArenasState.at(st_addr)
    sbase = kind * 16
    if fc <= 4
      if fc > 0 && st$wire_schema_syms[sbase] == su
        return ptr_load_u64(rec, 8) ## i64
      if fc > 1 && st$wire_schema_syms[sbase + 1] == su
        return ptr_load_u64(rec, 16) ## i64
      if fc > 2 && st$wire_schema_syms[sbase + 2] == su
        return ptr_load_u64(rec, 24) ## i64
      if fc > 3 && st$wire_schema_syms[sbase + 3] == su
        return ptr_load_u64(rec, 32) ## i64
    else
      ku = kind ## u64
      cslot = __wire_cache_idx(ku, su)
      cent = st$wire_field_cache[cslot]
      cidx = (cent >> 16) & 0xFFFF
      if cidx < fc && st$wire_schema_syms[sbase + (cidx ## i64)] == su
        return ptr_load_u64(rec, ((1 + cidx) << 3) ## i64) ## i64
      i = 0 ## u64
      while i < fc
        if st$wire_schema_syms[sbase + (i ## i64)] == su
          st$wire_field_cache[cslot] = __wire_cache_pack(ku, i, su)
          return ptr_load_u64(rec, ((1 + i) << 3) ## i64) ## i64
        i += 1
    if ec == 0 && (hdr & ((1 ## u64) << 62)) == 0
      return missing_val
    ep = rec + (((1 + fc) << 3) ## i64)
    i = 0 ## u64
    while i < ec
      if ptr_load_u64(ep, (i << 4) ## i64) == su
        return ptr_load_u64(ep, ((i << 4) + 8) ## i64) ## i64
      i += 1
    if (hdr & ((1 ## u64) << 62)) != 0
      return __wire_ovf_load(st_addr, off ## u32, sym, missing_val)
    return missing_val
  cnt = hdr & 0xFFFF_FFFF
  cap = hdr >> 32
  if off + 1 + (cap << 1) > cur
    __wire_checked_off(wire)
    return 0
  pairs = rec + 8
  if cnt <= 4
    if cnt > 0 && ptr_load_u64(pairs, 0) == su
      return ptr_load_u64(pairs, 8) ## i64
    if cnt > 1 && ptr_load_u64(pairs, 16) == su
      return ptr_load_u64(pairs, 24) ## i64
    if cnt > 2 && ptr_load_u64(pairs, 32) == su
      return ptr_load_u64(pairs, 40) ## i64
    if cnt > 3 && ptr_load_u64(pairs, 48) == su
      return ptr_load_u64(pairs, 56) ## i64
    return missing_val
  st = WCompilerArenasState.at(__arenas_state())
  ku = __wire_kind(wire) ## u64
  cslot = __wire_cache_idx(ku, su)
  cent = st$wire_field_cache[cslot]
  cidx = (cent >> 16) & 0xFFFF
  if cidx < cnt && ptr_load_u64(pairs, (cidx << 4) ## i64) == su
    return ptr_load_u64(pairs, ((cidx << 4) + 8) ## i64) ## i64
  start = 0 ## u64
  if ku == 265 && cnt >= 25 && (cent & 0xFFFF) == 265 && cidx >= 25 && (cent >> 32) == ((su ^ (su >> 20)) & 0xFFFF_FFFF)
    if cnt == 25
      return missing_val
    start = 25 ## i64
  i = start
  while i < cnt
    if ptr_load_u64(pairs, (i << 4) ## i64) == su
      st$wire_field_cache[cslot] = __wire_cache_pack(ku, i, su)
      return ptr_load_u64(pairs, ((i << 4) + 8) ## i64) ## i64
    i += 1
  if ku == 265 && cnt >= 25 && start == 0
    st$wire_field_cache[cslot] = __wire_cache_pack(265, 25, su)
  missing_val

fn w_wire_field_load(wire, sym) (i64, i64) i64
  Tungsten.export!("w_wire_field_load")
  __wire_field_load_impl(wire, sym, 3)

fn w_wire_field_load_nil(wire, sym) (i64, i64) i64
  Tungsten.export!("w_wire_field_load_nil")
  __wire_field_load_impl(wire, sym, 0)

fn w_wire_field_count(wire) (i64) i64
  Tungsten.export!("w_wire_field_count")
  off = __wire_checked_off(wire)
  hdr = ptr_load_u64(WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64, (off << 3) ## i64)
  if (hdr & ((1 ## u64) << 63)) != 0
    fc = (hdr >> 16) & 0xFFFF
    ec = hdr & 0xFFFF
    ovf = (hdr & ((1 ## u64) << 62)) != 0 ? (__wire_ovf_count_for(__arenas_state(), off ## u32) ## u64) : 0
    return (fc + ec + ovf) ## i64
  (hdr & 0xFFFF_FFFF) ## i64

fn w_wire_field_symbol_at(wire, index) (i64, i64) i64
  Tungsten.export!("w_wire_field_symbol_at")
  off = __wire_checked_off(wire)
  base = WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64
  hdr = ptr_load_u64(base, (off << 3) ## i64)
  if index < 0
    w_raise_cstr_msg("RuntimeError: w_wire_field_symbol_at: negative index")
  idx = index ## u64
  if (hdr & ((1 ## u64) << 63)) != 0
    fc = (hdr >> 16) & 0xFFFF
    ec = hdr & 0xFFFF
    st_addr = __ensure_wire_schemas(__arenas_state())
    if idx < fc
      return WCompilerArenasState.at(st_addr)$wire_schema_syms[__wire_kind(wire) * 16 + index] ## i64
    if idx < fc + ec
      return ptr_load_u64(base, ((off + 1 + fc + ((idx - fc) << 1)) << 3) ## i64) ## i64
    if (hdr & ((1 ## u64) << 62)) != 0
      nd_addr = __wire_ovf_nth(st_addr, off ## u32, (idx - fc - ec) ## u32)
      if nd_addr != 0
        return WWireOvfNodeView.at(nd_addr)$sym ## i64
    w_raise_cstr_msg("RuntimeError: w_wire_field_symbol_at: index exceeds packed record count")
  cnt = hdr & 0xFFFF_FFFF
  if idx >= cnt
    w_raise_cstr_msg("RuntimeError: w_wire_field_symbol_at: index exceeds record count")
  ptr_load_u64(base, ((off + 1 + (idx << 1)) << 3) ## i64) ## i64

fn w_wire_field_value_at(wire, index) (i64, i64) i64
  Tungsten.export!("w_wire_field_value_at")
  off = __wire_checked_off(wire)
  base = WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64
  hdr = ptr_load_u64(base, (off << 3) ## i64)
  if index < 0
    w_raise_cstr_msg("RuntimeError: w_wire_field_value_at: negative index")
  idx = index ## u64
  if (hdr & ((1 ## u64) << 63)) != 0
    fc = (hdr >> 16) & 0xFFFF
    ec = hdr & 0xFFFF
    if idx < fc
      return ptr_load_u64(base, ((off + 1 + idx) << 3) ## i64) ## i64
    if idx < fc + ec
      return ptr_load_u64(base, ((off + 1 + fc + ((idx - fc) << 1) + 1) << 3) ## i64) ## i64
    if (hdr & ((1 ## u64) << 62)) != 0
      nd_addr = __wire_ovf_nth(__arenas_state(), off ## u32, (idx - fc - ec) ## u32)
      if nd_addr != 0
        return WWireOvfNodeView.at(nd_addr)$val ## i64
    w_raise_cstr_msg("RuntimeError: w_wire_field_value_at: index exceeds packed record count")
  cnt = hdr & 0xFFFF_FFFF
  if idx >= cnt
    w_raise_cstr_msg("RuntimeError: w_wire_field_value_at: index exceeds record count")
  ptr_load_u64(base, ((off + 2 + (idx << 1)) << 3) ## i64) ## i64

fn w_wire_field_store(wire, sym, value) (i64, i64, i64) i64
  Tungsten.export!("w_wire_field_store")
  off = __wire_checked_off(wire)
  wa = WWireArenaView.at(__ll_wire_arena_addr(0))
  hdr = ptr_load_u64(wa$base ## i64, (off << 3) ## i64)
  su = sym ## u64
  if (hdr & ((1 ## u64) << 63)) != 0
    fc = (hdr >> 16) & 0xFFFF
    ec = hdr & 0xFFFF
    ecap = (hdr >> 32) & 0xFFFF
    kind = __wire_kind(wire)
    st_addr = __ensure_wire_schemas(__arenas_state())
    st = WCompilerArenasState.at(st_addr)
    sbase = kind * 16
    seqm = (st$wire_meta[kind] >> 32) & 0xFFFF
    i = 0 ## u64
    while i < fc
      if st$wire_schema_syms[sbase + (i ## i64)] == su
        cv = ((seqm & ((1 ## u64) << i)) != 0 && __wv_is_array?(value)) ? w_wire_sequence_from_array(value) : value
        ptr_store_u64(wa$base ## i64, ((off + 1 + i) << 3) ## i64, cv ## u64)
        return cv
      i += 1
    cv = __wire_canonical_val(wire, sym, value)
    rec = (wa$base ## i64) + ((off << 3) ## i64)
    ep = rec + (((1 + fc) << 3) ## i64)
    i = 0 ## u64
    while i < ec
      if ptr_load_u64(ep, (i << 4) ## i64) == su
        ptr_store_u64(ep, ((i << 4) + 8) ## i64, cv ## u64)
        return cv
      i += 1
    if ec < ecap
      ptr_store_u64(ep, (ec << 4) ## i64, su)
      ptr_store_u64(ep, ((ec << 4) + 8) ## i64, cv ## u64)
      ptr_store_u64(rec, 0, __wire_packed_hdr(fc, ec + 1, ecap, (hdr & ((1 ## u64) << 62)) != 0))
      return cv
    __wire_ovf_store(st_addr, off ## u32, sym, cv)
    ptr_store_u64(rec, 0, hdr | ((1 ## u64) << 62))
    return cv

  cv = __wire_canonical_val(wire, sym, value)
  rec = (wa$base ## i64) + ((off << 3) ## i64)
  hdr2 = ptr_load_u64(rec)
  cnt = hdr2 & 0xFFFF_FFFF
  cap = hdr2 >> 32
  pairs = rec + 8
  if cnt <= 4
    if cnt > 0 && ptr_load_u64(pairs, 0) == su
      ptr_store_u64(pairs, 8, cv ## u64)
      return cv
    if cnt > 1 && ptr_load_u64(pairs, 16) == su
      ptr_store_u64(pairs, 24, cv ## u64)
      return cv
    if cnt > 2 && ptr_load_u64(pairs, 32) == su
      ptr_store_u64(pairs, 40, cv ## u64)
      return cv
    if cnt > 3 && ptr_load_u64(pairs, 48) == su
      ptr_store_u64(pairs, 56, cv ## u64)
      return cv
    if cnt < 4 && cnt < cap
      ptr_store_u64(pairs, (cnt << 4) ## i64, su)
      ptr_store_u64(pairs, ((cnt << 4) + 8) ## i64, cv ## u64)
      ptr_store_u64(rec, 0, (cap << 32) | (cnt + 1))
      return cv
  st = WCompilerArenasState.at(__arenas_state())
  ku = __wire_kind(wire) ## u64
  cslot = __wire_cache_idx(ku, su)
  cent = st$wire_field_cache[cslot]
  cidx = (cent >> 16) & 0xFFFF
  if cidx < cnt && ptr_load_u64(pairs, (cidx << 4) ## i64) == su
    ptr_store_u64(pairs, ((cidx << 4) + 8) ## i64, cv ## u64)
    return cv
  i = 0 ## u64
  while i < cnt
    if ptr_load_u64(pairs, (i << 4) ## i64) == su
      ptr_store_u64(pairs, ((i << 4) + 8) ## i64, cv ## u64)
      st$wire_field_cache[cslot] = __wire_cache_pack(ku, i, su)
      return cv
    i += 1
  if cnt >= cap
    w_raise_cstr_msg("RuntimeError: w_wire_field_store: instruction exhausted spare field slots")
  ptr_store_u64(pairs, (cnt << 4) ## i64, su)
  ptr_store_u64(pairs, ((cnt << 4) + 8) ## i64, cv ## u64)
  ptr_store_u64(rec, 0, (cap << 32) | (cnt + 1))
  st$wire_field_cache[cslot] = __wire_cache_pack(ku, cnt, su)
  cv

fn w_wire_kind_extern(wire) (i64) i64
  Tungsten.export!("w_wire_kind_extern")
  Tungsten.alwaysinline!
  __wv_is_wire?(wire) ? __wire_kind(wire) : 0

fn w_wire_kind_sym(wire, table) (i64, i64) i64
  Tungsten.export!("w_wire_kind_sym")
  Tungsten.inline!
  if __wv_is_wire?(wire)
    id = __wire_kind(wire)
    if id > 0 && __wv_is_array?(table)
      am = WArrayMetaView.at(__wv_arr_ptr(table))
      if id < (am$size ## i64)
        return ptr_load_u64(am$slots ## i64, ((am$start ## i64) + id) << 3) ## i64
  0

fn w_is_wire_extern(value) (i64) i64
  Tungsten.export!("w_is_wire_extern")
  Tungsten.alwaysinline!
  __wv_is_wire?(value) ? 1 : 0

fn w_wire_store_reset(reserved) (i64) i64
  Tungsten.export!("w_wire_store_reset")
  wa = WWireArenaView.at(__ll_wire_arena_addr(0))
  keep = 1 ## u32
  if reserved > 1 && (reserved ## u64) <= (wa$cursor ## u64)
    keep = reserved ## u32
  wa$cursor = keep
  gen = wa$generation == 0 ? 2 : (wa$generation + 1)
  if gen == 0
    gen = 1 ## i64
  wa$generation = gen
  st_addr = ptr_load_u64(__ll_arena_state_slot_addr(0)) ## i64
  if st_addr != 0
    __wire_ovf_reset(st_addr, keep)
    st = WCompilerArenasState.at(st_addr)
    i = 0 ## i64
    while i < 4096
      st$wire_field_cache[i] = 0
      i += 1
  0

fn w_wire_arena_reset() i64
  Tungsten.export!("w_wire_arena_reset", "void", keep: true)
  w_wire_store_reset(0)

fn w_wire_store_mark() i64
  Tungsten.export!("w_wire_store_mark")
  cur = WWireArenaView.at(__ll_wire_arena_addr(0))$cursor
  cur != 0 ? (cur ## i64) : 1

fn w_wire_clone(wire) (i64) i64
  Tungsten.export!("w_wire_clone")
  wa = WWireArenaView.at(__ll_wire_arena_addr(0))
  if __wv_is_wire_seq?(wire)
    src = __wire_seq_checked_off(wire)
    cnt = src == 0 ? 0 : (ptr_load_u64(wa$base ## i64, (src << 3) ## i64) & 0xFFFF_FFFF)
    clone = __wire_seq_alloc(cnt)
    if cnt > 0
      base = wa$base ## i64
      memcpy(base + (((__wire_off(clone) + 1) << 3) ## i64), base + (((src + 1) << 3) ## i64), (cnt << 3) ## i64)
    return clone
  src = __wire_checked_off(wire)
  hdr = ptr_load_u64(wa$base ## i64, (src << 3) ## i64)
  kind = __wire_kind(wire)
  if (hdr & ((1 ## u64) << 63)) != 0
    fc = (hdr >> 16) & 0xFFFF
    ec = hdr & 0xFFFF
    ecap = (hdr >> 32) & 0xFFFF
    st_addr = __arenas_state()
    ovf_n = (hdr & ((1 ## u64) << 62)) != 0 ? (__wire_ovf_count_for(st_addr, src ## u32) ## u64) : 0
    dst_ecap = ec + ovf_n > ecap ? (ec + ovf_n) : ecap
    dst_off = __wire_packed_alloc_raw(fc, dst_ecap)
    base = wa$base ## i64
    copy_words = fc + (ec << 1)
    if copy_words > 0
      memcpy(base + (((dst_off + 1) << 3) ## i64), base + (((src + 1) << 3) ## i64), (copy_words << 3) ## i64)
    tot_ec = ec
    if ovf_n > 0
      st = WCompilerArenasState.at(st_addr)
      nodes = st$wire_ovf_nodes ## i64
      ep = base + (((dst_off + 1 + fc) << 3) ## i64)
      idx = st$wire_ovf_buckets[((src ## u32) & 1023) ## i64]
      while idx != 0
        nd = WWireOvfNodeView.at(nodes + ((idx - 1) ## i64) * 24)
        if nd$off == (src ## u32)
          ptr_store_u64(ep, (tot_ec << 4) ## i64, nd$sym)
          ptr_store_u64(ep, ((tot_ec << 4) + 8) ## i64, nd$val)
          tot_ec += 1
        idx = nd$next_idx
    ptr_store_u64(base, (dst_off << 3) ## i64, __wire_packed_hdr(fc, tot_ec, dst_ecap, false))
    return __box_wire(kind, dst_off)
  cnt = (hdr & 0xFFFF_FFFF) ## i64
  cap = (hdr >> 32) ## i64
  clone = w_wire_alloc_reserve(kind, cnt, cap - cnt)
  i = 0 ## i64
  while i < cnt
    base = wa$base ## i64
    sy = ptr_load_u64(base, ((src + 1 + ((i ## u64) << 1)) << 3) ## i64) ## i64
    vl = ptr_load_u64(base, ((src + 2 + ((i ## u64) << 1)) << 3) ## i64) ## i64
    w_wire_field_store_at(clone, i, sy, vl)
    i += 1
  clone

fn __is_pct_temp_str?(v) (i64) bool
  if !__wv_is_string?(v)
    return false
  mode = ((v ## u64) >> 1) & 7
  if mode <= 5
    return mode != 0 && (((v ## u64) >> 4) & 0xFF) == 37
  scratch = stack_alloc(16)
  len = __str_bytes_view(v, scratch)
  len > 0 && raw_load_u8(ptr_load_u64(scratch) ## i64, 0) == 37

fn __wire_temp_collect_val(val, out_arr, sym_val) (i64, i64, i64) bool
  if val == 0
    return true
  am = WArrayMetaView.at(__arr_writable(__wv_arr_ptr(out_arr)))
  if __wv_is_wire_seq?(val)
    soff = __wire_seq_checked_off(val)
    if soff == 0
      return true
    base = WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64
    scnt = ptr_load_u64(base, (soff << 3) ## i64) & 0xFFFF_FFFF
    si = 0 ## u64
    while si < scnt
      item = ptr_load_u64(base, ((soff + 1 + si) << 3) ## i64) ## i64
      if __is_pct_temp_str?(item)
        if am$size < am$cap
          ptr_store_u64(am$slots ## i64, (am$size ## i64) << 3, item ## u64)
          am$size = am$size + 1
        else
          w_array_push(out_arr, item)
      elsif __wv_is_hash?(item)
        iv = w_hash_get(item, sym_val)
        if __is_pct_temp_str?(iv)
          if am$size < am$cap
            ptr_store_u64(am$slots ## i64, (am$size ## i64) << 3, iv ## u64)
            am$size = am$size + 1
          else
            w_array_push(out_arr, iv)
      elsif __wv_is_array?(item) || __wv_is_small_array?(item) || __wv_is_big_array?(item)
        return false
      si += 1
    return true
  if __is_pct_temp_str?(val)
    if am$size < am$cap
      ptr_store_u64(am$slots ## i64, (am$size ## i64) << 3, val ## u64)
      am$size = am$size + 1
    else
      w_array_push(out_arr, val)
    return true
  if __wv_is_array?(val) || __wv_is_hash?(val) || __wv_is_small_array?(val) || __wv_is_big_array?(val)
    return false
  true

fn w_wire_temp_operands(wire) (i64) i64
  Tungsten.export!("w_wire_temp_operands")
  off = __wire_checked_off(wire)
  st_addr = __ensure_wire_schemas(__arenas_state())
  st = WCompilerArenasState.at(st_addr)
  tls = WRtCoreTls.at(__rt_tls())
  out = tls$wire_temp_arr ## i64
  if out == 0
    out = w_array_new(65, 32)
    am0 = WArrayMetaView.at(__wv_arr_ptr(out))
    am0$flags = am0$flags | 1
    tls$wire_temp_arr = out ## u64
  else
    am0 = WArrayMetaView.at(__wv_arr_ptr(out))
    am0$size = 0
    am0$start = 0
  base = WWireArenaView.at(__ll_wire_arena_addr(0))$base ## i64
  hdr = ptr_load_u64(base, (off << 3) ## i64)
  sym_temp = (wvalue_bits(:temp) ## u64)
  sym_val = (wvalue_bits(:value) ## i64)
  if (hdr & ((1 ## u64) << 63)) != 0
    fc = (hdr >> 16) & 0xFFFF
    ec = hdr & 0xFFFF
    tslot = (st$wire_meta[__wire_kind(wire)] >> 16) & 0xFF
    fi = 0 ## u64
    while fi < fc
      if fi != tslot
        if !__wire_temp_collect_val(ptr_load_u64(base, ((off + 1 + fi) << 3) ## i64) ## i64, out, sym_val)
          return 0
      fi += 1
    if ec > 0
      ep = base + (((off + 1 + fc) << 3) ## i64)
      ei = 0 ## u64
      while ei < ec
        if ptr_load_u64(ep, (ei << 4) ## i64) != sym_temp
          if !__wire_temp_collect_val(ptr_load_u64(ep, ((ei << 4) + 8) ## i64) ## i64, out, sym_val)
            return 0
        ei += 1
    if (hdr & ((1 ## u64) << 62)) != 0
      nodes = st$wire_ovf_nodes ## i64
      idx = st$wire_ovf_buckets[((off ## u32) & 1023) ## i64]
      while idx != 0
        nd = WWireOvfNodeView.at(nodes + ((idx - 1) ## i64) * 24)
        if nd$off == (off ## u32) && nd$sym != sym_temp
          if !__wire_temp_collect_val(nd$val ## i64, out, sym_val)
            return 0
        idx = nd$next_idx
    return out
  cnt = hdr & 0xFFFF_FFFF
  pairs = base + (((off + 1) << 3) ## i64)
  fi = 0 ## u64
  while fi < cnt
    if ptr_load_u64(pairs, (fi << 4) ## i64) != sym_temp
      if !__wire_temp_collect_val(ptr_load_u64(pairs, ((fi << 4) + 8) ## i64) ## i64, out, sym_val)
        return 0
    fi += 1
  out

fn __wire_asm_subst_kind?(k) (i64) bool
  (k >= 11 && k <= 22) || (k >= 198 && k <= 202)

fn __wire_subst_scalar_sym?(sym, kind) (i64, i64) bool
  if !__wv_is_symbol?(sym)
    return false
  cs = __sym_canonical_fast(sym)
  if cs == (wvalue_bits(:value) ## i64) || cs == (wvalue_bits(:lhs) ## i64) || cs == (wvalue_bits(:rhs) ## i64) || cs == (wvalue_bits(:ptr) ## i64) || cs == (wvalue_bits(:index) ## i64) || cs == (wvalue_bits(:raw) ## i64) || cs == (wvalue_bits(:boxed) ## i64) || cs == (wvalue_bits(:cond) ## i64) || cs == (wvalue_bits(:buf) ## i64) || cs == (wvalue_bits(:table) ## i64) || cs == (wvalue_bits(:arr) ## i64) || cs == (wvalue_bits(:idx) ## i64) || cs == (wvalue_bits(:arg) ## i64) || cs == (wvalue_bits(:dest) ## i64) || cs == (wvalue_bits(:base) ## i64) || cs == (wvalue_bits(:cap) ## i64) || cs == (wvalue_bits(:node) ## i64) || cs == (wvalue_bits(:a_value) ## i64) || cs == (wvalue_bits(:b_value) ## i64) || cs == (wvalue_bits(:receiver) ## i64) || cs == (wvalue_bits(:self_reg) ## i64) || cs == (wvalue_bits(:then_val) ## i64) || cs == (wvalue_bits(:else_val) ## i64) || cs == (wvalue_bits(:lhs_boxed) ## i64) || cs == (wvalue_bits(:rhs_boxed) ## i64) || cs == (wvalue_bits(:super_reg) ## i64) || cs == (wvalue_bits(:class_temp) ## i64) || cs == (wvalue_bits(:captures_ptr) ## i64) || cs == (wvalue_bits(:method_name_val) ## i64)
    return true
  if cs == (wvalue_bits(:val) ## i64)
    return kind == 32 || kind == 204
  if cs == (wvalue_bits(:outp) ## i64) || cs == (wvalue_bits(:ap) ## i64) || cs == (wvalue_bits(:bp) ## i64) || cs == (wvalue_bits(:vp) ## i64) || cs == (wvalue_bits(:twp) ## i64) || cs == (wvalue_bits(:ivp) ## i64) || cs == (wvalue_bits(:n) ## i64) || cs == (wvalue_bits(:ooff) ## i64) || cs == (wvalue_bits(:aoff) ## i64) || cs == (wvalue_bits(:boff) ## i64) || cs == (wvalue_bits(:bsc) ## i64) || cs == (wvalue_bits(:na) ## i64) || cs == (wvalue_bits(:nb) ## i64) || cs == (wvalue_bits(:hq) ## i64)
    return __wire_asm_subst_kind?(kind)
  false

fn w_wire_apply_subst(inst, subst) (i64, i64) i64
  Tungsten.export!("w_wire_apply_subst")
  if !__wv_is_wire?(inst) || __wv_is_wire_seq?(inst) || !__wv_is_hash?(subst)
    return 0
  if WHashMetaView.at(subst & -16)$count == 0
    return inst
  kind = __wire_kind(inst)
  if kind == 33 || kind == 42 || kind == 96 || kind == 98 || kind == 133 || kind == 154 || kind == 158 || kind == 214
    return inst
  wa = WWireArenaView.at(__ll_wire_arena_addr(0))
  src_off = __wire_checked_off(inst)
  hdr = ptr_load_u64(wa$base ## i64, (src_off << 3) ## i64)
  res = inst
  res_off = src_off
  cloned = false
  st_addr = __ensure_wire_schemas(__arenas_state())
  st = WCompilerArenasState.at(st_addr)
  if (hdr & ((1 ## u64) << 63)) != 0
    meta = st$wire_meta[kind]
    smask = (meta >> 48) & 0xFFFF
    qmask = st$wire_subst_seq_mask[kind] ## u64
    fc = (hdr >> 16) & 0xFFFF
    ec = hdr & 0xFFFF
    if smask == 0 && qmask == 0 && ec == 0 && (hdr & ((1 ## u64) << 62)) == 0
      return inst
    fi = 0 ## u64
    m = smask
    while m != 0
      if (m & 1) != 0
        val = ptr_load_u64(wa$base ## i64, ((src_off + 1 + fi) << 3) ## i64) ## i64
        if val != 0
          rep = w_hash_get(subst, val)
          if rep != 0
            if !cloned
              res = w_wire_clone(inst)
              res_off = __wire_off(res)
              cloned = true
            ptr_store_u64(wa$base ## i64, ((res_off + 1 + fi) << 3) ## i64, rep ## u64)
      m >>= 1
      fi += 1
    fi = 0 ## u64
    m = qmask
    while m != 0
      if (m & 1) != 0
        val = ptr_load_u64(wa$base ## i64, ((src_off + 1 + fi) << 3) ## i64) ## i64
        if val != 0 && __wv_is_wire_seq?(val)
          soff = __wire_seq_checked_off(val)
          if soff != 0
            scnt = ptr_load_u64(wa$base ## i64, (soff << 3) ## i64) & 0xFFFF_FFFF
            step = kind == 124 ? (2 ## u64) : (1 ## u64)
            nseq = 0 ## i64
            nsoff = 0 ## u64
            si = 0 ## u64
            while si < scnt
              item = ptr_load_u64(wa$base ## i64, ((soff + 1 + si) << 3) ## i64) ## i64
              rep = w_hash_get(subst, item)
              if rep != 0
                if !cloned
                  res = w_wire_clone(inst)
                  res_off = __wire_off(res)
                  cloned = true
                if nseq == 0
                  nseq = __wire_seq_alloc(scnt)
                  nsoff = __wire_off(nseq)
                  b2 = wa$base ## i64
                  memcpy(b2 + (((nsoff + 1) << 3) ## i64), b2 + (((soff + 1) << 3) ## i64), (scnt << 3) ## i64)
                ptr_store_u64(wa$base ## i64, ((nsoff + 1 + si) << 3) ## i64, rep ## u64)
              si += step
            if nseq != 0
              ptr_store_u64(wa$base ## i64, ((res_off + 1 + fi) << 3) ## i64, nseq ## u64)
      m >>= 1
      fi += 1
    if ec > 0 || (hdr & ((1 ## u64) << 62)) != 0
      ei = 0 ## u64
      while ei < ec
        b2 = wa$base ## i64
        sy = ptr_load_u64(b2, ((src_off + 1 + fc + (ei << 1)) << 3) ## i64) ## i64
        vl = ptr_load_u64(b2, ((src_off + 2 + fc + (ei << 1)) << 3) ## i64) ## i64
        if vl != 0 && __wire_subst_scalar_sym?(sy, kind)
          rep = w_hash_get(subst, vl)
          if rep != 0
            if !cloned
              res = w_wire_clone(inst)
              res_off = __wire_off(res)
              cloned = true
            ptr_store_u64(wa$base ## i64, ((res_off + 2 + fc + (ei << 1)) << 3) ## i64, rep ## u64)
        ei += 1
      if (hdr & ((1 ## u64) << 62)) != 0
        nodes = st$wire_ovf_nodes ## i64
        idx = st$wire_ovf_buckets[((src_off ## u32) & 1023) ## i64]
        while idx != 0
          nd = WWireOvfNodeView.at(nodes + ((idx - 1) ## i64) * 24)
          no = nd$off
          ns = nd$sym ## i64
          nv = nd$val ## i64
          nxt = nd$next_idx
          if no == (src_off ## u32) && nv != 0 && __wire_subst_scalar_sym?(ns, kind)
            rep = w_hash_get(subst, nv)
            if rep != 0
              if !cloned
                res = w_wire_clone(inst)
                res_off = __wire_off(res)
                cloned = true
              w_wire_field_store(res, ns, rep)
              nodes = st$wire_ovf_nodes ## i64
          idx = nxt
    return res

  cnt = hdr & 0xFFFF_FFFF
  fi = 0 ## u64
  while fi < cnt
    b2 = wa$base ## i64
    sy = ptr_load_u64(b2, ((src_off + 1 + (fi << 1)) << 3) ## i64) ## i64
    vl = ptr_load_u64(b2, ((src_off + 2 + (fi << 1)) << 3) ## i64) ## i64
    if vl != 0
      cs = __sym_canonical_fast(sy)
      if cs == (wvalue_bits(:args) ## i64) || cs == (wvalue_bits(:s) ## i64) || (kind == 141 && cs == (wvalue_bits(:fields) ## i64)) || (kind == 124 && cs == (wvalue_bits(:incoming) ## i64))
        if __wv_is_wire_seq?(vl)
          soff = __wire_seq_checked_off(vl)
          if soff != 0
            scnt = ptr_load_u64(wa$base ## i64, (soff << 3) ## i64) & 0xFFFF_FFFF
            step = kind == 124 ? (2 ## u64) : (1 ## u64)
            nseq = 0 ## i64
            nsoff = 0 ## u64
            si = 0 ## u64
            while si < scnt
              item = ptr_load_u64(wa$base ## i64, ((soff + 1 + si) << 3) ## i64) ## i64
              rep = w_hash_get(subst, item)
              if rep != 0
                if !cloned
                  res = w_wire_clone(inst)
                  res_off = __wire_off(res)
                  cloned = true
                if nseq == 0
                  nseq = __wire_seq_alloc(scnt)
                  nsoff = __wire_off(nseq)
                  b3 = wa$base ## i64
                  memcpy(b3 + (((nsoff + 1) << 3) ## i64), b3 + (((soff + 1) << 3) ## i64), (scnt << 3) ## i64)
                ptr_store_u64(wa$base ## i64, ((nsoff + 1 + si) << 3) ## i64, rep ## u64)
              si += step
            if nseq != 0
              ptr_store_u64(wa$base ## i64, ((res_off + 2 + (fi << 1)) << 3) ## i64, nseq ## u64)
      elsif __wire_subst_scalar_sym?(sy, kind)
        rep = w_hash_get(subst, vl)
        if rep != 0
          if !cloned
            res = w_wire_clone(inst)
            res_off = __wire_off(res)
            cloned = true
          ptr_store_u64(wa$base ## i64, ((res_off + 2 + (fi << 1)) << 3) ## i64, rep ## u64)
    fi += 1
  res

# ---- Core Graph (.twc / TWCORE1) Snapshot Serializer & Deserializer ----

fn __cg_mix(identity, kind) (u64, u8) u64
  Tungsten.alwaysinline!
  x = identity ^ ((kind ## u64) << 57)
  x ^= x >> 30
  x *= 0xBF58_476D_1CE4_E5B9
  x ^= x >> 27
  x *= 0x94D0_49BB_1331_11EB
  x ^ (x >> 31)

fn __cg_reserve(w_addr, extra) (i64, u64) bool
  w = WCoreGraphWriterView.at(w_addr)
  if w$failed != 0
    return false
  max_b = 0x4000_0000 ## u64
  if extra > max_b || w$size > (max_b - extra)
    w$failed = 1
    return false
  need = w$size + extra
  if need <= w$cap
    return true
  cap = w$cap != 0 ? w$cap : (4096 ## u64)
  while cap < need
    cap = cap > (max_b >> 1) ? max_b : (cap << 1)
  nb = realloc(w$data ## i64, cap ## i64) ## u64
  if nb == 0
    w$failed = 1
    return false
  w$data = nb
  w$cap = cap
  true

fn __cg_put_bytes(w_addr, src, n) (i64, i64, u64) i64
  if !__cg_reserve(w_addr, n)
    return 0
  w = WCoreGraphWriterView.at(w_addr)
  if n > 0
    memcpy((w$data ## i64) + (w$size ## i64), src, n ## i64)
    w$size = w$size + n
  0

fn __cg_put_u8(w_addr, v) (i64, u8) i64
  Tungsten.inline!
  if !__cg_reserve(w_addr, 1)
    return 0
  w = WCoreGraphWriterView.at(w_addr)
  raw_store_u8(w$data ## i64, w$size ## i64, v)
  w$size = w$size + 1
  0

fn __cg_put_u16(w_addr, v) (i64, u16) i64
  Tungsten.inline!
  if !__cg_reserve(w_addr, 2)
    return 0
  w = WCoreGraphWriterView.at(w_addr)
  raw_store_u16(w$data ## i64, w$size ## i64, v)
  w$size = w$size + 2
  0

fn __cg_put_u32(w_addr, v) (i64, u32) i64
  Tungsten.inline!
  if !__cg_reserve(w_addr, 4)
    return 0
  w = WCoreGraphWriterView.at(w_addr)
  raw_store_u32(w$data ## i64, w$size ## i64, v)
  w$size = w$size + 4
  0

fn __cg_put_u64(w_addr, v) (i64, u64) i64
  Tungsten.inline!
  if !__cg_reserve(w_addr, 8)
    return 0
  w = WCoreGraphWriterView.at(w_addr)
  raw_store_u64(w$data ## i64, w$size ## i64, v)
  w$size = w$size + 8
  0

fn __cg_seen_grow(w_addr) (i64) bool
  w = WCoreGraphWriterView.at(w_addr)
  ncap = w$seen_cap != 0 ? (w$seen_cap << 1) : (1024 ## u64)
  nxt = calloc(ncap ## i64, 16) ## i64
  if nxt == 0
    w$failed = 1
    return false
  old_s = w$seen ## i64
  if old_s != 0
    mask = ncap - 1
    oc = w$seen_cap ## i64
    i = 0 ## i64
    while i < oc
      sl = WCoreGraphSeenView.at(old_s + i * 16)
      if sl$used != 0
        at = __cg_mix(sl$identity, sl$kind) & mask
        while WCoreGraphSeenView.at(nxt + (at ## i64) * 16)$used != 0
          at = (at + 1) & mask
        memcpy(nxt + (at ## i64) * 16, old_s + i * 16, 16)
      i += 1
    free(old_s)
  w$seen = nxt ## u64
  w$seen_cap = ncap
  true

fn __cg_seen_id(w_addr, identity, kind, id_out_p) (i64, u64, u8, i64) i64
  w = WCoreGraphWriterView.at(w_addr)
  if w$seen_cap == 0 || (w$seen_count + 1) * 10 >= w$seen_cap * 7
    if !__cg_seen_grow(w_addr)
      return -1
  mask = w$seen_cap - 1
  seen_p = w$seen ## i64
  at = __cg_mix(identity, kind) & mask
  while true
    sl = WCoreGraphSeenView.at(seen_p + (at ## i64) * 16)
    if sl$used == 0
      break
    if sl$identity == identity && sl$kind == kind
      ptr_store_u32(id_out_p, sl$id)
      return 1
    at = (at + 1) & mask
  id = w$seen_count ## u32
  w$seen_count = w$seen_count + 1
  sl = WCoreGraphSeenView.at(seen_p + (at ## i64) * 16)
  sl$identity = identity
  sl$id = id
  sl$kind = kind ## u8
  sl$used = 1
  ptr_store_u32(id_out_p, id)
  0

fn __cg_write_ast_slab(w_addr, root_val, id, root_kid, depth) (i64, i64, u32, i64, i64) i64
  w = WCoreGraphWriterView.at(w_addr)
  ast = WAstStoreView.at(__ll_ast_store_addr(0))
  st = WCompilerArenasState.at(__ensure_ast_schemas(__arenas_state()))
  maps = stack_alloc(128)
  memset(maps, 0, 128)
  node_map = maps
  body_map = maps + 24
  intern_map = maps + 48
  ext_map = maps + 72
  is_new_p = maps + 96
  pair_tmp = maps + 104

  nw_cap = 1024 ## i64
  nw_cur = st$ast_width[root_kid] ## i64
  nw_buf = malloc(nw_cap << 3) ## i64
  bw_cap = 1024 ## i64
  bw_cur = 0 ## i64
  bw_arrays = 0 ## i64
  bw_buf = malloc(bw_cap << 3) ## i64
  in_cap = 256 ## i64
  in_cur = 0 ## i64
  in_ids = malloc(in_cap << 2) ## i64
  ex_cap = 64 ## i64
  ex_cur = 0 ## i64
  ex_vals = malloc(ex_cap << 3) ## i64
  ps_cap = 256 ## i64
  ps_cur = 0 ## i64
  ps_offs = malloc(ps_cap << 2) ## i64
  ps_vals = malloc(ps_cap << 3) ## i64
  os_cap = 16 ## i64
  os_cur = 0 ## i64
  os_recs = malloc(os_cap * 24) ## i64
  sp_cap = 16 ## i64
  sp_cur = 0 ## i64
  sp_recs = malloc(sp_cap * 24) ## i64
  an_cap = 16 ## i64
  an_cur = 0 ## i64
  an_recs = malloc(an_cap * 16) ## i64
  ly_cap = 16 ## i64
  ly_cur = 0 ## i64
  ly_recs = malloc(ly_cap * 24) ## i64
  st_cap = 256 ## i64
  st_sp = 1 ## i64
  stack = malloc(st_cap * 24) ## i64
  bool_flags = 0 ## u8

  root_off = __node_offset(root_val)
  root_sc = __node_sc(root_val)
  __lin_map_get_or_put(node_map, root_off, is_new_p, 0 ## u32)
  memcpy(nw_buf, (ast$node_base ## i64) + ((root_off << 3) ## i64), nw_cur << 3)

  # Record root node metadata
  se0 = __span_load_raw(root_off ## u32)
  if se0 != 0
    if (se0 >> 63) != 0
      ptr_store_u32(ps_offs, 0, 0)
      ptr_store_u64(ps_vals, 0, se0)
      ps_cur = 1 ## i64
    else
      __span_unpack_entry(se0, pair_tmp)
      ptr_store_u64(os_recs, 0, 0)
      ptr_store_u64(os_recs, 8, ptr_load_u64(pair_tmp))
      ptr_store_u64(os_recs, 16, ptr_load_u64(pair_tmp, 8))
      os_cur = 1 ## i64
  if ast$analysis_count > 0
    as0 = __sidecar_find(ast$analysis_keys ## i64, ast$analysis_cap, root_val ## u64)
    if as0 != 0xFFFF_FFFF
      ptr_store_u64(an_recs, ((root_kid ## u64) << 32) | ((root_sc ## u64) << 48))
      ptr_store_u64(an_recs, 8, ptr_load_u64(ast$analysis_values ## i64, (as0 ## i64) << 3))
      an_cur = 1 ## i64
  if ast$layout_count > 0
    ls0 = __sidecar_find(ast$layout_keys ## i64, ast$layout_cap, root_val ## u64)
    if ls0 != 0xFFFF_FFFF
      lv0 = WAstLayoutValView.at((ast$layout_values ## i64) + (ls0 ## i64) * 24)
      if lv0$present != 0
        ptr_store_u64(ly_recs, ((root_kid ## u64) << 32) | ((root_sc ## u64) << 48) | ((lv0$present ## u64) << 56))
        ptr_store_u64(ly_recs, 8, lv0$ivar_offsets)
        ptr_store_u64(ly_recs, 16, lv0$ivar_count)
        ly_cur = 1 ## i64
  if ast$sparse_count > 0
    ss0 = __sparse_find(root_val ## u64)
    ri0 = ss0 == 0xFFFF_FFFF ? 0xFFFF_FFFF : ptr_load_u32(ast$sparse_heads ## i64, (ss0 ## i64) << 2)
    while ri0 != 0xFFFF_FFFF
      if sp_cur == sp_cap
        sp_cap <<= 1
        sp_recs = realloc(sp_recs, sp_cap * 24) ## i64
      rv0 = WAstSparseRecView.at((ast$sparse_records ## i64) + (ri0 ## i64) * 24)
      ptr_store_u64(sp_recs + sp_cur * 24, ((root_kid ## u64) << 32) | ((root_sc ## u64) << 48))
      ptr_store_u64(sp_recs + sp_cur * 24, 8, rv0$sym ## u64)
      ptr_store_u64(sp_recs + sp_cur * 24, 16, rv0$val)
      sp_cur += 1
      ri0 = rv0$next_idx

  f0 = WAstLinFrameView.at(stack)
  f0$kind = 0
  f0$dst_off = 0
  f0$idx = 0
  f0$len = nw_cur ## u32
  f0$ptr = 0

  while st_sp > 0 && w$failed == 0
    fr = WAstLinFrameView.at(stack + (st_sp - 1) * 24)
    if fr$idx >= fr$len
      st_sp -= 1
    else
      cur_idx = fr$idx ## i64
      fr$idx = (cur_idx + 1) ## u32
      fk = fr$kind
      fdst = fr$dst_off ## i64
      sv = (fk == 0 ? ptr_load_u64(nw_buf, (fdst + cur_idx) << 3) : ptr_load_u64(bw_buf, (fdst + cur_idx) << 3)) ## i64
      if sv != 0 && sv != 1 && sv != 2 && !__wv_is_int?(sv) && !__wv_is_double?(sv)
        if __wv_is_rope?(sv)
          sv = w_rope_flatten(sv)
        encoded = sv
        if __wv_is_node?(sv)
          ckid = __wv_node_kind(sv)
          if ckid < 1 || ckid > 148
            w$failed = 1
          else
            cst = st$ast_storage[ckid]
            if cst == 2 && ckid == 39
              boff = __node_offset(sv)
              tr = (boff > 0 && boff < (ast$node_cursor ## u64) && ptr_load_u64(ast$node_base ## i64, (boff << 3) ## i64) == 2) ? 1 : 0
              bool_flags = bool_flags | (tr != 0 ? 2 : 1)
              encoded = __box_node_compact(0, tr != 0 ? 2 : 1)
            elsif cst == 1
              cw = st$ast_width[ckid] ## i64
              coff = __node_offset(sv)
              csc = __node_sc(sv)
              if cw == 0 || coff == 0 || coff + (cw ## u64) > (ast$node_cursor ## u64)
                w$failed = 1
              else
                crel = __lin_map_get_or_put(node_map, coff, is_new_p, nw_cur ## u32) ## i64
                if ptr_load_u32(is_new_p) != 0
                  if nw_cur + cw > nw_cap
                    while nw_cap < nw_cur + cw
                      nw_cap <<= 1
                    nw_buf = realloc(nw_buf, nw_cap << 3) ## i64
                  nw_cur += cw
                  memcpy(nw_buf + (crel << 3), (ast$node_base ## i64) + ((coff << 3) ## i64), cw << 3)
                  se = __span_load_raw(coff ## u32)
                  if se != 0
                    if (se >> 63) != 0
                      if ps_cur == ps_cap
                        ps_cap <<= 1
                        ps_offs = realloc(ps_offs, ps_cap << 2) ## i64
                        ps_vals = realloc(ps_vals, ps_cap << 3) ## i64
                      ptr_store_u32(ps_offs, ps_cur << 2, crel ## u32)
                      ptr_store_u64(ps_vals, ps_cur << 3, se)
                      ps_cur += 1
                    else
                      __span_unpack_entry(se, pair_tmp)
                      if os_cur == os_cap
                        os_cap <<= 1
                        os_recs = realloc(os_recs, os_cap * 24) ## i64
                      ptr_store_u64(os_recs + os_cur * 24, crel ## u64)
                      ptr_store_u64(os_recs + os_cur * 24, 8, ptr_load_u64(pair_tmp))
                      ptr_store_u64(os_recs + os_cur * 24, 16, ptr_load_u64(pair_tmp, 8))
                      os_cur += 1
                  meta_hdr = (crel ## u64) | ((ckid ## u64) << 32) | ((csc ## u64) << 48)
                  if ast$analysis_count > 0
                    as_s = __sidecar_find(ast$analysis_keys ## i64, ast$analysis_cap, sv ## u64)
                    if as_s != 0xFFFF_FFFF
                      if an_cur == an_cap
                        an_cap <<= 1
                        an_recs = realloc(an_recs, an_cap * 16) ## i64
                      ptr_store_u64(an_recs + an_cur * 16, meta_hdr)
                      ptr_store_u64(an_recs + an_cur * 16, 8, ptr_load_u64(ast$analysis_values ## i64, (as_s ## i64) << 3))
                      an_cur += 1
                  if ast$layout_count > 0
                    ls_s = __sidecar_find(ast$layout_keys ## i64, ast$layout_cap, sv ## u64)
                    if ls_s != 0xFFFF_FFFF
                      lv_s = WAstLayoutValView.at((ast$layout_values ## i64) + (ls_s ## i64) * 24)
                      if lv_s$present != 0
                        if ly_cur == ly_cap
                          ly_cap <<= 1
                          ly_recs = realloc(ly_recs, ly_cap * 24) ## i64
                        ptr_store_u64(ly_recs + ly_cur * 24, meta_hdr | ((lv_s$present ## u64) << 56))
                        ptr_store_u64(ly_recs + ly_cur * 24, 8, lv_s$ivar_offsets)
                        ptr_store_u64(ly_recs + ly_cur * 24, 16, lv_s$ivar_count)
                        ly_cur += 1
                  if ast$sparse_count > 0
                    ss_s = __sparse_find(sv ## u64)
                    ri = ss_s == 0xFFFF_FFFF ? 0xFFFF_FFFF : ptr_load_u32(ast$sparse_heads ## i64, (ss_s ## i64) << 2)
                    while ri != 0xFFFF_FFFF
                      if sp_cur == sp_cap
                        sp_cap <<= 1
                        sp_recs = realloc(sp_recs, sp_cap * 24) ## i64
                      rv = WAstSparseRecView.at((ast$sparse_records ## i64) + (ri ## i64) * 24)
                      ptr_store_u64(sp_recs + sp_cur * 24, meta_hdr)
                      ptr_store_u64(sp_recs + sp_cur * 24, 8, rv$sym ## u64)
                      ptr_store_u64(sp_recs + sp_cur * 24, 16, rv$val)
                      sp_cur += 1
                      ri = rv$next_idx
                  if st_sp == st_cap
                    st_cap <<= 1
                    stack = realloc(stack, st_cap * 24) ## i64
                  nf = WAstLinFrameView.at(stack + st_sp * 24)
                  nf$kind = 0
                  nf$dst_off = crel ## u32
                  nf$idx = 0
                  nf$len = cw ## u32
                  nf$ptr = 0
                  st_sp += 1
                encoded = __box_node(ckid, csc, crel ## u64)
            elsif cst == 4
              su = sv ## u64
              orig_id = ((su & 0x1000_0000_0000) != 0 ? (su & 0x3F_FFFF_FFFF) : (su & 0xFFFF_FFFF)) ## u32
              if orig_id == 0 || orig_id >= ast$intern_next_id
                w$failed = 1
              else
                lidx = __lin_map_get_or_put(intern_map, orig_id ## u64, is_new_p, in_cur ## u32)
                if ptr_load_u32(is_new_p) != 0
                  if in_cur == in_cap
                    in_cap <<= 1
                    in_ids = realloc(in_ids, in_cap << 2) ## i64
                  ptr_store_u32(in_ids, in_cur << 2, orig_id)
                  in_cur += 1
                encoded = __box_node_compact(ckid, lidx ## u64)
            elsif cst != 3 && cst != 5 && cst != 6 && cst != 7
              w$failed = 1
        elsif __wv_is_body?(sv)
          blen = __body_len(sv) ## i64
          if blen > 0
            boff = __body_off(sv) ## i64
            if boff + blen > (ast$body_cursor ## i64)
              w$failed = 1
            else
              brel = __lin_map_get_or_put(body_map, sv ## u64, is_new_p, bw_cur ## u32) ## i64
              if ptr_load_u32(is_new_p) != 0
                if bw_cur + blen > bw_cap
                  while bw_cap < bw_cur + blen
                    bw_cap <<= 1
                  bw_buf = realloc(bw_buf, bw_cap << 3) ## i64
                bw_cur += blen
                bw_arrays += 1
                memcpy(bw_buf + (brel << 3), (ast$body_base ## i64) + (boff << 3), blen << 3)
                if st_sp == st_cap
                  st_cap <<= 1
                  stack = realloc(stack, st_cap * 24) ## i64
                nf = WAstLinFrameView.at(stack + st_sp * 24)
                nf$kind = 1
                nf$dst_off = brel ## u32
                nf$idx = 0
                nf$len = blen ## u32
                nf$ptr = 0
                st_sp += 1
              encoded = __box_body(brel ## u64, blen ## u64)
        elsif __wv_is_stringy?(sv) && (((sv ## u64) >> 1) & 7) <= 5
          encoded = sv
        elsif __wv_is_stringy?(sv) || __wv_is_bigint?(sv) || __wv_is_array?(sv) || __wv_is_hash?(sv) || __wv_is_wire?(sv) || __wv_is_location?(sv)
          eidx = __lin_map_get_or_put(ext_map, sv ## u64, is_new_p, ex_cur ## u32)
          if ptr_load_u32(is_new_p) != 0
            if ex_cur == ex_cap
              ex_cap <<= 1
              ex_vals = realloc(ex_vals, ex_cap << 3) ## i64
            ptr_store_u64(ex_vals, ex_cur << 3, sv ## u64)
            ex_cur += 1
          encoded = __box_node_compact(31, eidx ## u64)
        elsif __wv_is_obj?(sv)
          w$failed = 1

        if fk == 0
          ptr_store_u64(nw_buf, (fdst + cur_idx) << 3, encoded ## u64)
        else
          ptr_store_u64(bw_buf, (fdst + cur_idx) << 3, encoded ## u64)

  if w$failed == 0
    w$in_ast_slab = 1
    __cg_put_u8(w_addr, 14 ## u8)
    __cg_put_u32(w_addr, id)
    __cg_put_u16(w_addr, root_kid ## u16)
    __cg_put_u8(w_addr, root_sc ## u8)
    __cg_put_u8(w_addr, bool_flags ## u8)
    __cg_put_u32(w_addr, nw_cur ## u32)
    __cg_put_u32(w_addr, bw_cur ## u32)
    __cg_put_u32(w_addr, bw_arrays ## u32)
    __cg_put_u32(w_addr, in_cur ## u32)
    __cg_put_u32(w_addr, ex_cur ## u32)
    __cg_put_u32(w_addr, ps_cur ## u32)
    __cg_put_u32(w_addr, os_cur ## u32)
    __cg_put_u32(w_addr, sp_cur ## u32)
    __cg_put_u32(w_addr, an_cur ## u32)
    __cg_put_u32(w_addr, ly_cur ## u32)
    sbuf = stack_alloc(16)
    i = 0 ## i64
    while i < in_cur && w$failed == 0
      istr = ptr_load_u64(ast$intern_values ## i64, (ptr_load_u32(in_ids, i << 2) ## i64) << 3) ## i64
      ilen = __str_bytes_view(istr, sbuf)
      __cg_put_u32(w_addr, ilen ## u32)
      __cg_put_bytes(w_addr, ptr_load_u64(sbuf) ## i64, ilen ## u64)
      i += 1
    i = 0 ## i64
    while i < ex_cur && w$failed == 0
      __cg_write_val(w_addr, ptr_load_u64(ex_vals, i << 3) ## i64, depth + 1)
      i += 1
    __cg_put_bytes(w_addr, nw_buf, (nw_cur << 3) ## u64)
    if bw_cur > 0
      __cg_put_bytes(w_addr, bw_buf, (bw_cur << 3) ## u64)
    if ps_cur > 0
      __cg_put_bytes(w_addr, ps_offs, (ps_cur << 2) ## u64)
      __cg_put_bytes(w_addr, ps_vals, (ps_cur << 3) ## u64)
    i = 0 ## i64
    while i < os_cur && w$failed == 0
      __cg_put_u32(w_addr, ptr_load_u64(os_recs + i * 24) ## u32)
      __cg_write_val(w_addr, ptr_load_u64(os_recs + i * 24, 8) ## i64, depth + 1)
      __cg_write_val(w_addr, ptr_load_u64(os_recs + i * 24, 16) ## i64, depth + 1)
      i += 1
    i = 0 ## i64
    while i < sp_cur && w$failed == 0
      mhdr = ptr_load_u64(sp_recs + i * 24)
      __cg_put_u32(w_addr, (mhdr & 0xFFFF_FFFF) ## u32)
      __cg_put_u16(w_addr, ((mhdr >> 32) & 0xFFFF) ## u16)
      __cg_put_u8(w_addr, ((mhdr >> 48) & 0xFF) ## u8)
      __cg_write_val(w_addr, ptr_load_u64(sp_recs + i * 24, 8) ## i64, depth + 1)
      __cg_write_val(w_addr, ptr_load_u64(sp_recs + i * 24, 16) ## i64, depth + 1)
      i += 1
    i = 0 ## i64
    while i < an_cur && w$failed == 0
      mhdr = ptr_load_u64(an_recs + i * 16)
      __cg_put_u32(w_addr, (mhdr & 0xFFFF_FFFF) ## u32)
      __cg_put_u16(w_addr, ((mhdr >> 32) & 0xFFFF) ## u16)
      __cg_put_u8(w_addr, ((mhdr >> 48) & 0xFF) ## u8)
      __cg_write_val(w_addr, ptr_load_u64(an_recs + i * 16, 8) ## i64, depth + 1)
      i += 1
    i = 0 ## i64
    while i < ly_cur && w$failed == 0
      mhdr = ptr_load_u64(ly_recs + i * 24)
      pres = ((mhdr >> 56) & 0xFF) ## u8
      __cg_put_u32(w_addr, (mhdr & 0xFFFF_FFFF) ## u32)
      __cg_put_u16(w_addr, ((mhdr >> 32) & 0xFFFF) ## u16)
      __cg_put_u8(w_addr, ((mhdr >> 48) & 0xFF) ## u8)
      __cg_put_u8(w_addr, pres)
      if (pres & 1) != 0
        __cg_write_val(w_addr, ptr_load_u64(ly_recs + i * 24, 8) ## i64, depth + 1)
      if (pres & 2) != 0
        __cg_write_val(w_addr, ptr_load_u64(ly_recs + i * 24, 16) ## i64, depth + 1)
      i += 1
    w$in_ast_slab = 0

  mi = 0 ## i64
  while mi < 4
    mv = WAstLinMapView.at(maps + mi * 24)
    if mv$keys != 0
      free(mv$keys ## i64)
      free(mv$vals ## i64)
    mi += 1
  free(nw_buf)
  free(bw_buf)
  free(in_ids)
  free(ex_vals)
  free(ps_offs)
  free(ps_vals)
  free(os_recs)
  free(sp_recs)
  free(an_recs)
  free(ly_recs)
  free(stack)
  0

fn __cg_write_val(w_addr, val_in, depth) (i64, i64, i64) i64
  w = WCoreGraphWriterView.at(w_addr)
  if w$failed != 0
    return 0
  if depth > 256
    w$failed = 1
    return 0
  value = __wv_is_rope?(val_in) ? w_rope_flatten(val_in) : val_in
  if __wv_is_stringy?(value)
    sbuf = stack_alloc(16)
    slen = __str_bytes_view(value, sbuf)
    if slen > 0x0400_0000
      w$failed = 1
      return 0
    __cg_put_u8(w_addr, (__wv_is_symbol?(value) ? 2 : 1) ## u8)
    __cg_put_u32(w_addr, slen ## u32)
    __cg_put_bytes(w_addr, ptr_load_u64(sbuf) ## i64, slen ## u64)
    return 0

  st_addr = __ensure_ast_schemas(__arenas_state())
  st = WCompilerArenasState.at(st_addr)
  if __wv_is_node?(value)
    kid = __wv_node_kind(value)
    if kid < 1 || kid > 148
      w$failed = 1
      return 0
    storage = st$ast_storage[kid]
    if storage == 4
      txt = w_ast_intern_str_of(value)
      if !__wv_is_stringy?(txt)
        w$failed = 1
        return 0
      __cg_put_u8(w_addr, 9 ## u8)
      __cg_put_u16(w_addr, kid ## u16)
      __cg_write_val(w_addr, txt, depth + 1)
      return 0
    if storage == 3 || storage == 5 || storage == 6 || storage == 7
      __cg_put_u8(w_addr, 8 ## u8)
      __cg_put_u64(w_addr, value ## u64)
      return 0
    if storage != 1 && storage != 2
      w$failed = 1
      return 0

  if __wv_is_bigint?(value)
    __cg_put_u8(w_addr, 12 ## u8)
    __cg_write_val(w_addr, w_bigint_to_s_extern(value), depth + 1)
    return 0

  ref_kind = 0 ## i64
  identity = 0 ## u64
  if __wv_is_array?(value)
    ref_kind = 1 ## i64
    identity = __wv_arr_ptr(value) ## u64
  elsif __wv_is_hash?(value)
    ref_kind = 2 ## i64
    identity = (value & -16) ## u64
  elsif __wv_is_wire?(value)
    ref_kind = 3 ## i64
    identity = __wire_off(value)
  elsif __wv_is_node?(value)
    ref_kind = 4 ## i64
    identity = value ## u64
  elsif __wv_is_body?(value)
    ref_kind = 5 ## i64
    identity = value ## u64

  if ref_kind != 0
    id_p = stack_alloc(8)
    prior = __cg_seen_id(w_addr, identity, ref_kind ## u8, id_p)
    if prior < 0
      return 0
    id = ptr_load_u32(id_p) ## u32
    if prior != 0
      __cg_put_u8(w_addr, 6 ## u8)
      __cg_put_u32(w_addr, id)
      return 0

    if ref_kind == 1
      am = WArrayMetaView.at(identity ## i64)
      if am$ebits != 65 || am$size < 0
        w$failed = 1
        return 0
      sz = am$size ## i64
      __cg_put_u8(w_addr, 3 ## u8)
      __cg_put_u32(w_addr, id)
      __cg_put_u32(w_addr, sz ## u32)
      aslots = am$slots ## i64
      astart = am$start ## i64
      ai = 0 ## i64
      while ai < sz && w$failed == 0
        __cg_write_val(w_addr, ptr_load_u64(aslots, (astart + ai) << 3) ## i64, depth + 1)
        ai += 1
      return 0

    if ref_kind == 2
      hm = WHashMetaView.at(identity ## i64)
      __cg_put_u8(w_addr, 4 ## u8)
      __cg_put_u32(w_addr, id)
      __cg_put_u32(w_addr, hm$count)
      used = hm$used ## i64
      keys = hm$keys ## i64
      vals = hm$values ## i64
      written = 0 ## u32
      hi = 0 ## i64
      while hi < used && w$failed == 0
        k = ptr_load_u64(keys, hi << 3) ## i64
        if k != 4
          __cg_write_val(w_addr, k, depth + 1)
          if w$failed == 0
            __cg_write_val(w_addr, ptr_load_u64(vals, hi << 3) ## i64, depth + 1)
          written += 1
        hi += 1
      if written != hm$count
        w$failed = 1
      return 0

    if ref_kind == 5
      boff = __body_off(value)
      bcnt = __body_len(value)
      ast = WAstStoreView.at(__ll_ast_store_addr(0))
      if boff + bcnt > (ast$body_cursor ## u64)
        w$failed = 1
        return 0
      __cg_put_u8(w_addr, 11 ## u8)
      __cg_put_u32(w_addr, id)
      __cg_put_u32(w_addr, bcnt ## u32)
      bbase = ast$body_base ## i64
      i = 0 ## u64
      while i < bcnt && w$failed == 0
        __cg_write_val(w_addr, ptr_load_u64(bbase, ((boff + i) << 3) ## i64) ## i64, depth + 1)
        i += 1
      return 0

    if ref_kind == 4
      kid = __wv_node_kind(value)
      width = st$ast_width[kid] ## u64
      off = __node_offset(value)
      ast = WAstStoreView.at(__ll_ast_store_addr(0))
      if width == 0 || off == 0 || off + width > (ast$node_cursor ## u64)
        w$failed = 1
        return 0
      if w$in_ast_slab == 0 && (kid == 92 || kid == 139)
        return __cg_write_ast_slab(w_addr, value, id, kid, depth)
      __cg_put_u8(w_addr, 10 ## u8)
      __cg_put_u32(w_addr, id)
      __cg_put_u16(w_addr, kid ## u16)
      i = 0 ## u64
      while i < width && w$failed == 0
        __cg_write_val(w_addr, ptr_load_u64(ast$node_base ## i64, ((off + i) << 3) ## i64) ## i64, depth + 1)
        i += 1
      sidecars = 0 ## u8
      as_s = __sidecar_find(ast$analysis_keys ## i64, ast$analysis_cap, value ## u64)
      if as_s != 0xFFFF_FFFF
        sidecars = sidecars | 1
      ls_s = __sidecar_find(ast$layout_keys ## i64, ast$layout_cap, value ## u64)
      if ls_s != 0xFFFF_FFFF
        lv_s = WAstLayoutValView.at((ast$layout_values ## i64) + (ls_s ## i64) * 24)
        if (lv_s$present & 1) != 0
          sidecars = sidecars | 2
        if (lv_s$present & 2) != 0
          sidecars = sidecars | 4
      sloc = __span_get_one(value, 0)
      sloc_end = __span_get_one(value, 1)
      if sloc != 0 && sloc != 3
        sidecars = sidecars | 8
      if sloc_end != 0 && sloc_end != 3
        sidecars = sidecars | 16
      __cg_put_u8(w_addr, sidecars ## u8)
      if (sidecars & 1) != 0
        __cg_write_val(w_addr, ptr_load_u64(ast$analysis_values ## i64, (as_s ## i64) << 3) ## i64, depth + 1)
      if (sidecars & 2) != 0
        __cg_write_val(w_addr, WAstLayoutValView.at((ast$layout_values ## i64) + (ls_s ## i64) * 24)$ivar_offsets ## i64, depth + 1)
      if (sidecars & 4) != 0
        __cg_write_val(w_addr, WAstLayoutValView.at((ast$layout_values ## i64) + (ls_s ## i64) * 24)$ivar_count ## i64, depth + 1)
      if (sidecars & 8) != 0
        __cg_write_val(w_addr, sloc, depth + 1)
      if (sidecars & 16) != 0
        __cg_write_val(w_addr, sloc_end, depth + 1)
      if w$failed != 0
        return 0
      sp_cnt = 0 ## u32
      sp_s = __sparse_find(value ## u64)
      ri = sp_s == 0xFFFF_FFFF ? 0xFFFF_FFFF : ptr_load_u32(ast$sparse_heads ## i64, (sp_s ## i64) << 2)
      while ri != 0xFFFF_FFFF
        sp_cnt += 1
        ri = WAstSparseRecView.at((ast$sparse_records ## i64) + (ri ## i64) * 24)$next_idx
      __cg_put_u32(w_addr, sp_cnt)
      ri = sp_s == 0xFFFF_FFFF ? 0xFFFF_FFFF : ptr_load_u32(ast$sparse_heads ## i64, (sp_s ## i64) << 2)
      while ri != 0xFFFF_FFFF && w$failed == 0
        rv = WAstSparseRecView.at((ast$sparse_records ## i64) + (ri ## i64) * 24)
        __cg_write_val(w_addr, rv$sym, depth + 1)
        __cg_write_val(w_addr, rv$val ## i64, depth + 1)
        ri = rv$next_idx
      return 0

    wa = WWireArenaView.at(__ll_wire_arena_addr(0))
    if __wv_is_wire_seq?(value)
      soff = __wire_seq_checked_off(value)
      scnt = soff == 0 ? 0 : (ptr_load_u64(wa$base ## i64, (soff << 3) ## i64) & 0xFFFF_FFFF)
      __cg_put_u8(w_addr, 7 ## u8)
      __cg_put_u32(w_addr, id)
      __cg_put_u32(w_addr, scnt ## u32)
      i = 0 ## u64
      while i < scnt && w$failed == 0
        __cg_write_val(w_addr, ptr_load_u64(wa$base ## i64, ((soff + 1 + i) << 3) ## i64) ## i64, depth + 1)
        i += 1
      return 0

    woff = __wire_checked_off(value)
    whdr = ptr_load_u64(wa$base ## i64, (woff << 3) ## i64)
    if (whdr & ((1 ## u64) << 63)) != 0
      fc = (whdr >> 16) & 0xFFFF
      ec = whdr & 0xFFFF
      ecap = (whdr >> 32) & 0xFFFF
      ovf_n = (whdr & ((1 ## u64) << 62)) != 0 ? (__wire_ovf_count_for(st_addr, woff ## u32) ## u64) : 0
      tot_ex = ec + ovf_n
      if tot_ex > 0xFFFF
        w$failed = 1
        return 0
      __cg_put_u8(w_addr, 13 ## u8)
      __cg_put_u32(w_addr, id)
      __cg_put_u16(w_addr, __wire_kind(value) ## u16)
      __cg_put_u16(w_addr, fc ## u16)
      __cg_put_u16(w_addr, tot_ex ## u16)
      __cg_put_u16(w_addr, (tot_ex > ecap ? tot_ex : ecap) ## u16)
      i = 0 ## u64
      while i < fc && w$failed == 0
        __cg_write_val(w_addr, ptr_load_u64(wa$base ## i64, ((woff + 1 + i) << 3) ## i64) ## i64, depth + 1)
        i += 1
      i = 0 ## u64
      while i < ec && w$failed == 0
        __cg_write_val(w_addr, ptr_load_u64(wa$base ## i64, ((woff + 1 + fc + (i << 1)) << 3) ## i64) ## i64, depth + 1)
        __cg_write_val(w_addr, ptr_load_u64(wa$base ## i64, ((woff + 2 + fc + (i << 1)) << 3) ## i64) ## i64, depth + 1)
        i += 1
      if ovf_n > 0 && w$failed == 0
        nodes = st$wire_ovf_nodes ## i64
        idx = st$wire_ovf_buckets[((woff ## u32) & 1023) ## i64]
        while idx != 0 && w$failed == 0
          nd = WWireOvfNodeView.at(nodes + ((idx - 1) ## i64) * 24)
          if nd$off == (woff ## u32)
            __cg_write_val(w_addr, nd$sym ## i64, depth + 1)
            __cg_write_val(w_addr, nd$val ## i64, depth + 1)
          idx = nd$next_idx
      return 0

    wcnt = whdr & 0xFFFF_FFFF
    wcap = whdr >> 32
    if wcnt > 0xFFFF || wcap > 0xFFFF
      w$failed = 1
      return 0
    __cg_put_u8(w_addr, 5 ## u8)
    __cg_put_u32(w_addr, id)
    __cg_put_u16(w_addr, __wire_kind(value) ## u16)
    __cg_put_u16(w_addr, wcnt ## u16)
    __cg_put_u16(w_addr, wcap ## u16)
    i = 0 ## u64
    while i < wcnt && w$failed == 0
      __cg_write_val(w_addr, ptr_load_u64(wa$base ## i64, ((woff + 1 + (i << 1)) << 3) ## i64) ## i64, depth + 1)
      __cg_write_val(w_addr, ptr_load_u64(wa$base ## i64, ((woff + 2 + (i << 1)) << 3) ## i64) ## i64, depth + 1)
      i += 1
    return 0

  if __wv_is_obj?(value)
    w$failed = 1
    return 0
  __cg_put_u8(w_addr, 0 ## u8)
  __cg_put_u64(w_addr, value ## u64)
  0

fn __cg_get_u8(r_addr) (i64) u8
  Tungsten.alwaysinline!
  r = WCoreGraphReaderView.at(r_addr)
  if r$failed != 0 || r$off >= r$size
    r$failed = 1
    return 0
  v = raw_load_u8(r$data ## i64, r$off ## i64)
  r$off = r$off + 1
  v

fn __cg_get_u16(r_addr) (i64) u16
  Tungsten.alwaysinline!
  r = WCoreGraphReaderView.at(r_addr)
  if r$failed != 0 || r$size - r$off < 2
    r$failed = 1
    return 0
  v = raw_load_u16(r$data ## i64, r$off ## i64)
  r$off = r$off + 2
  v

fn __cg_get_u32(r_addr) (i64) u32
  Tungsten.alwaysinline!
  r = WCoreGraphReaderView.at(r_addr)
  if r$failed != 0 || r$size - r$off < 4
    r$failed = 1
    return 0
  v = raw_load_u32(r$data ## i64, r$off ## i64)
  r$off = r$off + 4
  v

fn __cg_get_u64(r_addr) (i64) u64
  Tungsten.alwaysinline!
  r = WCoreGraphReaderView.at(r_addr)
  if r$failed != 0 || r$size - r$off < 8
    r$failed = 1
    return 0
  v = raw_load_u64(r$data ## i64, r$off ## i64)
  r$off = r$off + 8
  v

fn __cg_def_ref(r_addr, id, val) (i64, u32, i64) bool
  r = WCoreGraphReaderView.at(r_addr)
  if (id ## u64) != r$ref_count
    r$failed = 1
    return false
  if r$ref_count == r$ref_cap
    ncap = r$ref_cap != 0 ? (r$ref_cap << 1) : (1024 ## u64)
    nb = realloc(r$refs ## i64, (ncap << 3) ## i64) ## u64
    if nb == 0
      r$failed = 1
      return false
    r$refs = nb
    r$ref_cap = ncap
  ptr_store_u64(r$refs ## i64, (r$ref_count << 3) ## i64, val ## u64)
  r$ref_count = r$ref_count + 1
  true

fn __cg_read_ast_slab(r_addr, id, depth) (i64, u32, i64) i64
  r = WCoreGraphReaderView.at(r_addr)
  root_kid = __cg_get_u16(r_addr) ## i64
  root_sc = __cg_get_u8(r_addr) ## i64
  bool_flags = __cg_get_u8(r_addr)
  nw_cur = __cg_get_u32(r_addr) ## u64
  bw_cur = __cg_get_u32(r_addr) ## u64
  bw_arrays = __cg_get_u32(r_addr)
  in_cur = __cg_get_u32(r_addr) ## u64
  ex_cur = __cg_get_u32(r_addr) ## u64
  ps_cur = __cg_get_u32(r_addr) ## u64
  os_cur = __cg_get_u32(r_addr) ## u64
  sp_cur = __cg_get_u32(r_addr) ## u64
  an_cur = __cg_get_u32(r_addr) ## u64
  ly_cur = __cg_get_u32(r_addr) ## u64

  st_addr = __ensure_ast_schemas(__arenas_state())
  st = WCompilerArenasState.at(st_addr)
  ast_addr = __ll_ast_store_addr(0)
  ast = WAstStoreView.at(ast_addr)
  max_body = 0x2000_0000 ## u64
  if r$failed != 0 || root_kid < 1 || root_kid > 148 || st$ast_storage[root_kid] != 1 || root_sc >= 3 || nw_cur < (st$ast_width[root_kid] ## u64) || nw_cur > 0x0800_0000 || bw_cur > max_body || (ast$body_cursor ## u64) + bw_cur > max_body || in_cur > 0x0100_0000 || ex_cur > 0x0100_0000 || ps_cur > nw_cur || os_cur > nw_cur || sp_cur > 0x0100_0000 || an_cur > nw_cur || ly_cur > nw_cur
    r$failed = 1
    return 0

  if (bool_flags & 1) != 0
    w_ast_bool_cached(0)
  if (bool_flags & 2) != 0
    w_ast_bool_cached(1)

  if ast$node_cursor == 0
    ast$node_cursor = 1
  req_nw = (ast$node_cursor ## u64) + nw_cur
  if req_nw > 0xFFFF_FFFF
    r$failed = 1
    return 0
  if req_nw > (ast$node_cap ## u64)
    __node_arena_grow_slow(ast_addr, req_nw)
  node_base = ast$node_cursor ## u64
  ast$node_cursor = req_nw ## u32

  body_base = bw_cur > 0 ? __body_arena_alloc(bw_cur) : (0 ## u64)
  ast$body_count = ast$body_count + bw_arrays

  root_val = __box_node(root_kid, root_sc, node_base)
  if !__cg_def_ref(r_addr, id, root_val)
    return 0

  stack_in = stack_alloc(1024)
  stack_ex = stack_alloc(512)
  in_remap = in_cur <= 256 ? stack_in : (malloc((in_cur << 2) ## i64) ## i64)
  ex_vals = ex_cur <= 64 ? stack_ex : (malloc((ex_cur << 3) ## i64) ## i64)

  i = 0 ## u64
  while i < in_cur && r$failed == 0
    slen = __cg_get_u32(r_addr) ## u64
    if r$failed != 0 || slen > 0x0400_0000 || r$off > r$size || slen > r$size - r$off
      r$failed = 1
    else
      sbytes = (r$data ## i64) + (r$off ## i64)
      r$off = r$off + slen
      ptr_store_u32(in_remap, (i << 2) ## i64, __intern_id_for_bytes(sbytes, slen ## i64))
    i += 1

  i = 0 ## u64
  while i < ex_cur && r$failed == 0
    ptr_store_u64(ex_vals, (i << 3) ## i64, __cg_read_val(r_addr, depth + 1) ## u64)
    i += 1

  nw_bytes = nw_cur << 3
  bw_bytes = bw_cur << 3
  ps_bytes = ps_cur * 12
  if r$failed == 0 && (r$off > r$size || nw_bytes + bw_bytes + ps_bytes > r$size - r$off)
    r$failed = 1

  if r$failed == 0
    ndst = (ast$node_base ## i64) + ((node_base << 3) ## i64)
    memcpy(ndst, (r$data ## i64) + (r$off ## i64), nw_bytes ## i64)
    r$off = r$off + nw_bytes
    body_delta = body_base << 16
    b_false = ast$bool_node0
    b_true = ast$bool_node1
    i = 0 ## u64
    while i < nw_cur && r$failed == 0
      wv = ptr_load_u64(ndst, (i << 3) ## i64)
      if __wv_is_node?(wv ## i64)
        if (wv & 0x1000_0000_0000) == 0
          ptr_store_u64(ndst, (i << 3) ## i64, wv + node_base)
        else
          ck = (wv >> 39) & 0x1F
          if ck >= 22 && ck <= 28
            idx = wv & 0xFFFF_FFFF
            if idx >= in_cur
              r$failed = 1
            else
              ptr_store_u64(ndst, (i << 3) ## i64, (wv & 0xFFFF_FFC0_0000_0000) | (ptr_load_u32(in_remap, (idx << 2) ## i64) ## u64))
          elsif ck == 31
            idx = wv & 0xFFFF_FFFF
            if idx >= ex_cur
              r$failed = 1
            else
              ptr_store_u64(ndst, (i << 3) ## i64, ptr_load_u64(ex_vals, (idx << 3) ## i64))
          elsif ck == 0
            ptr_store_u64(ndst, (i << 3) ## i64, (wv & 0xFFFF_FFFF) == 2 ? b_true : b_false)
      elsif __wv_is_body?(wv ## i64)
        if (wv & 0xFFFF) != 0
          ptr_store_u64(ndst, (i << 3) ## i64, wv + body_delta)
      i += 1

    if bw_cur > 0 && r$failed == 0
      bdst = (ast$body_base ## i64) + ((body_base << 3) ## i64)
      memcpy(bdst, (r$data ## i64) + (r$off ## i64), bw_bytes ## i64)
      r$off = r$off + bw_bytes
      i = 0 ## u64
      while i < bw_cur && r$failed == 0
        wv = ptr_load_u64(bdst, (i << 3) ## i64)
        if __wv_is_node?(wv ## i64)
          if (wv & 0x1000_0000_0000) == 0
            ptr_store_u64(bdst, (i << 3) ## i64, wv + node_base)
          else
            ck = (wv >> 39) & 0x1F
            if ck >= 22 && ck <= 28
              idx = wv & 0xFFFF_FFFF
              if idx >= in_cur
                r$failed = 1
              else
                ptr_store_u64(bdst, (i << 3) ## i64, (wv & 0xFFFF_FFC0_0000_0000) | (ptr_load_u32(in_remap, (idx << 2) ## i64) ## u64))
            elsif ck == 31
              idx = wv & 0xFFFF_FFFF
              if idx >= ex_cur
                r$failed = 1
              else
                ptr_store_u64(bdst, (i << 3) ## i64, ptr_load_u64(ex_vals, (idx << 3) ## i64))
            elsif ck == 0
              ptr_store_u64(bdst, (i << 3) ## i64, (wv & 0xFFFF_FFFF) == 2 ? b_true : b_false)
        elsif __wv_is_body?(wv ## i64)
          if (wv & 0xFFFF) != 0
            ptr_store_u64(bdst, (i << 3) ## i64, wv + body_delta)
        i += 1

    if ps_cur > 0 && r$failed == 0
      po_p = (r$data ## i64) + (r$off ## i64)
      pv_p = po_p + ((ps_cur << 2) ## i64)
      r$off = r$off + ps_bytes
      do_rebase = r$loc_old_file_id > 0 && r$loc_new_file_id > 0 && r$loc_old_file_id != r$loc_new_file_id
      fid_mask = (0x3FFF ## u64) << 49
      old_fb = ((r$loc_old_file_id ## u64) & 0x3FFF) << 49
      new_fb = ((r$loc_new_file_id ## u64) & 0x3FFF) << 49
      i = 0 ## u64
      while i < ps_cur && r$failed == 0
        roff = raw_load_u32(po_p, (i << 2) ## i64) ## u64
        sv = raw_load_u64(pv_p, (i << 3) ## i64)
        if roff >= nw_cur || (sv >> 63) == 0
          r$failed = 1
        else
          if do_rebase && (sv & fid_mask) == old_fb
            sv = (sv & (fid_mask ^ 0xFFFF_FFFF_FFFF_FFFF)) | new_fb
          __span_store_raw((node_base + roff) ## u32, sv)
        i += 1

    i = 0 ## u64
    while i < os_cur && r$failed == 0
      roff = __cg_get_u32(r_addr) ## u64
      sloc = __cg_read_val(r_addr, depth + 1)
      sloc_e = __cg_read_val(r_addr, depth + 1)
      if r$failed != 0 || roff >= nw_cur
        r$failed = 1
      else
        __span_set_off((node_base + roff) ## u32, sloc, sloc_e)
      i += 1

    i = 0 ## u64
    while i < sp_cur && r$failed == 0
      roff = __cg_get_u32(r_addr) ## u64
      skid = __cg_get_u16(r_addr) ## i64
      ssc = __cg_get_u8(r_addr) ## i64
      sy = __cg_read_val(r_addr, depth + 1)
      vl = __cg_read_val(r_addr, depth + 1)
      if r$failed != 0 || roff >= nw_cur || !__wv_is_symbol?(sy)
        r$failed = 1
      else
        w_ast_sparse_set(__box_node(skid, ssc, node_base + roff), sy, vl)
      i += 1

    i = 0 ## u64
    while i < an_cur && r$failed == 0
      roff = __cg_get_u32(r_addr) ## u64
      skid = __cg_get_u16(r_addr) ## i64
      ssc = __cg_get_u8(r_addr) ## i64
      avl = __cg_read_val(r_addr, depth + 1)
      if r$failed != 0 || roff >= nw_cur
        r$failed = 1
      else
        w_ast_analysis_set(__box_node(skid, ssc, node_base + roff), avl)
      i += 1

    i = 0 ## u64
    while i < ly_cur && r$failed == 0
      roff = __cg_get_u32(r_addr) ## u64
      skid = __cg_get_u16(r_addr) ## i64
      ssc = __cg_get_u8(r_addr) ## i64
      pres = __cg_get_u8(r_addr)
      if r$failed != 0 || roff >= nw_cur || (pres & 252) != 0
        r$failed = 1
      else
        nkey = __box_node(skid, ssc, node_base + roff)
        if (pres & 1) != 0
          v1 = __cg_read_val(r_addr, depth + 1)
          if r$failed == 0
            w_ast_ivar_offsets_set(nkey, v1)
        if (pres & 2) != 0 && r$failed == 0
          v2 = __cg_read_val(r_addr, depth + 1)
          if r$failed == 0
            w_ast_ivar_count_set(nkey, v2)
      i += 1

  if in_cur > 256
    free(in_remap)
  if ex_cur > 64
    free(ex_vals)
  r$failed != 0 ? 0 : root_val

fn __cg_read_val(r_addr, depth) (i64, i64) i64
  r = WCoreGraphReaderView.at(r_addr)
  if r$failed != 0 || depth > 256
    r$failed = 1
    return 0
  tag = __cg_get_u8(r_addr)
  if r$failed != 0
    return 0

  if tag == 0
    val = __cg_get_u64(r_addr) ## i64
    if r$failed == 0 && r$loc_old_file_id > 0 && r$loc_new_file_id > 0 && __wv_is_location?(val) && (((val ## u64) >> 43) & 3) == 2 && ((((val ## u64) >> 29) & 0x3FFF) ## i32) == r$loc_old_file_id
      val = __box_loc_file_off(r$loc_new_file_id ## i64, (val ## u64) & 0x1FFF_FFFF)
    if r$failed != 0 || __wv_is_stringy?(val) || __wv_is_array?(val) || __wv_is_wire?(val) || __wv_is_node?(val) || __wv_is_body?(val) || __wv_is_obj?(val) || __wv_is_bigint?(val)
      r$failed = 1
      return 0
    return val

  if tag == 1 || tag == 2
    len = __cg_get_u32(r_addr) ## u64
    if r$failed != 0 || len > 0x0400_0000 || r$off > r$size || len > r$size - r$off
      r$failed = 1
      return 0
    bytes = (r$data ## i64) + (r$off ## i64)
    r$off = r$off + len
    if tag == 1
      if len <= 5
        return __box_sso_ptr(bytes, len ## i64)
      if r$str_cache != 0 && len <= 128
        h = w_rt_hash_wyhash(bytes, len ## i64) ## u64
        sl = WCoreGraphTextSlotView.at((r$str_cache ## i64) + ((h & 2047) ## i64) * 32)
        if sl$bytes != 0 && (sl$len ## u64) == len && sl$hash == h && memcmp(sl$bytes ## i64, bytes, len ## i64) == 0
          return sl$val ## i64
        sv = w_rt_string_n(bytes, len ## i64)
        sl$bytes = bytes ## u64
        sl$len = len ## u32
        sl$hash = h
        sl$val = sv ## u64
        return sv
      return w_rt_string_n(bytes, len ## i64)
    if len <= 5
      return (__box_sso_ptr(bytes, len ## i64) | 1)
    if r$sym_cache != 0
      h = w_rt_hash_wyhash(bytes, len ## i64) ## u64
      sl = WCoreGraphTextSlotView.at((r$sym_cache ## i64) + ((h & 1023) ## i64) * 32)
      if sl$bytes != 0 && (sl$len ## u64) == len && sl$hash == h && memcmp(sl$bytes ## i64, bytes, len ## i64) == 0
        return sl$val ## i64
      sym = __make_canon_sym_n(bytes, len ## i64)
      sl$bytes = bytes ## u64
      sl$len = len ## u32
      sl$hash = h
      sl$val = sym ## u64
      return sym
    return __make_canon_sym_n(bytes, len ## i64)

  st_addr = __ensure_ast_schemas(__arenas_state())
  st = WCompilerArenasState.at(st_addr)

  if tag == 8
    val = __cg_get_u64(r_addr) ## i64
    if r$failed != 0 || !__wv_is_node?(val)
      r$failed = 1
      return 0
    kid8 = __wv_node_kind(val)
    cst = (kid8 >= 1 && kid8 <= 148) ? st$ast_storage[kid8] : (0 ## u8)
    if kid8 < 1 || kid8 > 148 || (cst != 3 && cst != 5 && cst != 6 && cst != 7) || st$ast_width[kid8] != 0
      r$failed = 1
      return 0
    return val

  if tag == 9
    kid9 = __cg_get_u16(r_addr) ## i64
    if r$failed != 0 || kid9 < 1 || kid9 > 148 || st$ast_storage[kid9] != 4
      r$failed = 1
      return 0
    txt9 = __cg_read_val(r_addr, depth + 1)
    if r$failed != 0 || !__wv_is_stringy?(txt9)
      r$failed = 1
      return 0
    return w_ast_intern_node(kid9, txt9)

  if tag == 12
    txt12 = __cg_read_val(r_addr, depth + 1)
    if r$failed != 0 || !__wv_is_stringy?(txt12)
      r$failed = 1
      return 0
    bv = w_bigint_from_dec_str(txt12)
    if !__wv_is_bigint?(bv)
      r$failed = 1
      return 0
    return bv

  if tag == 6
    rid = __cg_get_u32(r_addr) ## u64
    if r$failed != 0 || rid >= r$ref_count
      r$failed = 1
      return 0
    return ptr_load_u64(r$refs ## i64, (rid << 3) ## i64) ## i64

  id = __cg_get_u32(r_addr)
  if r$failed != 0
    return 0

  if tag == 3
    cnt = __cg_get_u32(r_addr) ## u64
    if r$failed != 0 || cnt > 0x0100_0000 || r$off > r$size || cnt > r$size - r$off
      r$failed = 1
      return 0
    val = __arr_new_inline_w64(cnt ## i64)
    if !__cg_def_ref(r_addr, id, val)
      return 0
    aslots = WArrayMetaView.at(__wv_arr_ptr(val))$slots ## i64
    i = 0 ## u64
    while i < cnt && r$failed == 0
      ptr_store_u64(aslots, (i << 3) ## i64, __cg_read_val(r_addr, depth + 1) ## u64)
      i += 1
    return val

  if tag == 4
    cnt = __cg_get_u32(r_addr) ## u64
    if r$failed != 0 || cnt > 0x0100_0000 || r$off > r$size || cnt > ((r$size - r$off) >> 1)
      r$failed = 1
      return 0
    val = w_rt_hash_new_with_cap(cnt ## i64)
    if !__cg_def_ref(r_addr, id, val)
      return 0
    i = 0 ## u64
    while i < cnt && r$failed == 0
      k = __cg_read_val(r_addr, depth + 1)
      it = __cg_read_val(r_addr, depth + 1)
      if r$failed == 0
        w_hash_set(val, k, it)
      i += 1
    return val

  if tag == 11
    cnt = __cg_get_u32(r_addr) ## u64
    ast = WAstStoreView.at(__ll_ast_store_addr(0))
    if r$failed != 0 || cnt > 0xFFFF || (ast$body_cursor ## u64) + cnt > 0x2000_0000 || r$off > r$size || cnt > r$size - r$off
      r$failed = 1
      return 0
    off = cnt == 0 ? (0 ## u64) : __body_arena_alloc(cnt)
    val = __box_body(off, cnt)
    if !__cg_def_ref(r_addr, id, val)
      return 0
    i = 0 ## u64
    while i < cnt && r$failed == 0
      it = __cg_read_val(r_addr, depth + 1)
      if r$failed == 0
        ptr_store_u64(ast$body_base ## i64, ((off + i) << 3) ## i64, it ## u64)
      i += 1
    if cnt > 0
      ast$body_count = ast$body_count + 1
    return val

  if tag == 14
    return __cg_read_ast_slab(r_addr, id, depth)

  if tag == 10
    kid10 = __cg_get_u16(r_addr) ## i64
    if r$failed != 0 || kid10 < 1 || kid10 > 148 || (st$ast_storage[kid10] != 1 && st$ast_storage[kid10] != 2)
      r$failed = 1
      return 0
    width = st$ast_width[kid10] ## u64
    if width == 0 || width > 16
      r$failed = 1
      return 0
    sc = width <= 2 ? 0 : (width == 3 ? 1 : 2)
    val = w_node_alloc(kid10, sc)
    if !__cg_def_ref(r_addr, id, val)
      return 0
    i = 0 ## u64
    while i < width && r$failed == 0
      fld = __cg_read_val(r_addr, depth + 1)
      if r$failed == 0
        w_node_field_store(val, i ## i64, fld)
      i += 1
    sidecars = __cg_get_u8(r_addr)
    if r$failed != 0 || (sidecars & 224) != 0
      r$failed = 1
      return 0
    if (sidecars & 1) != 0
      av = __cg_read_val(r_addr, depth + 1)
      if r$failed == 0
        w_ast_analysis_set(val, av)
    if (sidecars & 2) != 0 && r$failed == 0
      ov = __cg_read_val(r_addr, depth + 1)
      if r$failed == 0
        w_ast_ivar_offsets_set(val, ov)
    if (sidecars & 4) != 0 && r$failed == 0
      cv = __cg_read_val(r_addr, depth + 1)
      if r$failed == 0
        w_ast_ivar_count_set(val, cv)
    sloc = 0 ## i64
    sloc_e = 0 ## i64
    if (sidecars & 8) != 0 && r$failed == 0
      sloc = __cg_read_val(r_addr, depth + 1)
    if (sidecars & 16) != 0 && r$failed == 0
      sloc_e = __cg_read_val(r_addr, depth + 1)
    if (sidecars & 24) != 0 && r$failed == 0
      w_ast_span_set(val, sloc, sloc_e)
    sp_cnt = __cg_get_u32(r_addr) ## u64
    if r$failed != 0 || sp_cnt > 0x0100_0000 || r$off > r$size || sp_cnt > ((r$size - r$off) >> 1)
      r$failed = 1
      return 0
    j = 0 ## u64
    while j < sp_cnt && r$failed == 0
      sy = __cg_read_val(r_addr, depth + 1)
      it = __cg_read_val(r_addr, depth + 1)
      if r$failed != 0 || !__wv_is_symbol?(sy)
        r$failed = 1
      else
        w_ast_sparse_set(val, sy, it)
      j += 1
    return val

  wa = WWireArenaView.at(__ll_wire_arena_addr(0))
  if tag == 7
    cnt = __cg_get_u32(r_addr) ## u64
    if r$failed != 0 || cnt > 0x0100_0000 || r$off > r$size || cnt > r$size - r$off
      r$failed = 1
      return 0
    val = __wire_seq_alloc(cnt)
    if !__cg_def_ref(r_addr, id, val)
      return 0
    off = __wire_off(val)
    i = 0 ## u64
    while i < cnt && r$failed == 0
      it = __cg_read_val(r_addr, depth + 1)
      if r$failed == 0
        ptr_store_u64(wa$base ## i64, ((off + 1 + i) << 3) ## i64, it ## u64)
      i += 1
    return val

  if tag == 13
    __ensure_wire_schemas(st_addr)
    kind = __cg_get_u16(r_addr) ## i64
    fc = __cg_get_u16(r_addr) ## u64
    ec = __cg_get_u16(r_addr) ## u64
    ecap = __cg_get_u16(r_addr) ## u64
    meta = (kind > 0 && kind < 275) ? st$wire_meta[kind] : (0 ## u64)
    if r$failed != 0 || kind <= 0 || kind >= 275 || ((meta >> 24) & 0xFF) == 0 || (meta & 0xFF) != fc || ecap < ec || ecap > 2048 || r$off > r$size || (fc + (ec << 1)) > r$size - r$off
      r$failed = 1
      return 0
    off = __wire_packed_alloc_raw(fc, ecap)
    val = __box_wire(kind, off)
    if !__cg_def_ref(r_addr, id, val)
      return 0
    i = 0 ## u64
    while i < fc && r$failed == 0
      it = __cg_read_val(r_addr, depth + 1)
      if r$failed == 0
        ptr_store_u64(wa$base ## i64, ((off + 1 + i) << 3) ## i64, it ## u64)
      i += 1
    i = 0 ## u64
    while i < ec && r$failed == 0
      sy = __cg_read_val(r_addr, depth + 1)
      it = __cg_read_val(r_addr, depth + 1)
      if r$failed != 0 || !__wv_is_symbol?(sy)
        r$failed = 1
      else
        ptr_store_u64(wa$base ## i64, ((off + 1 + fc + (i << 1)) << 3) ## i64, sy ## u64)
        ptr_store_u64(wa$base ## i64, ((off + 2 + fc + (i << 1)) << 3) ## i64, it ## u64)
      i += 1
    if r$failed == 0
      ptr_store_u64(wa$base ## i64, (off << 3) ## i64, __wire_packed_hdr(fc, ec, ecap, false))
    return val

  if tag == 5
    kind5 = __cg_get_u16(r_addr) ## i64
    wcnt = __cg_get_u16(r_addr) ## i64
    wcap = __cg_get_u16(r_addr) ## i64
    if r$failed != 0 || kind5 <= 0 || kind5 > 511 || wcap < wcnt || wcap > 2048 || r$off > r$size || (wcnt ## u64) > ((r$size - r$off) >> 1)
      r$failed = 1
      return 0
    val = w_wire_alloc_reserve(kind5, wcnt, wcap - wcnt)
    if !__cg_def_ref(r_addr, id, val)
      return 0
    wi = 0 ## i64
    while wi < wcnt && r$failed == 0
      sy = __cg_read_val(r_addr, depth + 1)
      it = __cg_read_val(r_addr, depth + 1)
      if r$failed != 0 || !__wv_is_symbol?(sy)
        r$failed = 1
      else
        w_wire_field_store_at(val, wi, sy, it)
      wi += 1
    return val

  r$failed = 1
  0

fn w_core_cache_write(path_val, value) (i64, i64) i64
  Tungsten.export!("w_core_cache_write")
  sbuf = stack_alloc(96)
  plen = __str_bytes_view(path_val, sbuf)
  pp = ptr_load_u64(sbuf) ## i64
  cpath = malloc(plen + 1) ## i64
  if plen > 0
    memcpy(cpath, pp, plen)
  raw_store_u8(cpath, plen, 0)
  op_buf = sbuf + 80
  raw_store_u64(op_buf, 0, 0x6966_5F65_7469_7277)
  raw_store_u32(op_buf, 8, 0x0000_656C)
  w_sandbox_gate(op_buf, cpath)

  w_addr = sbuf + 16
  memset(w_addr, 0, 64)
  # Magic: "TWCORE1\0" = 0x0031_4552_4F43_5754 little-endian
  __cg_put_u64(w_addr, 0x0031_4552_4F43_5754)
  __cg_put_u32(w_addr, 0x0407_E958)
  __cg_put_u32(w_addr, 0x0102_0304)
  __cg_put_u64(w_addr, 0 ## u64)
  __cg_put_u64(w_addr, 0 ## u64)
  __cg_write_val(w_addr, value, 0)

  w = WCoreGraphWriterView.at(w_addr)
  if w$failed != 0 || w$size < 32
    if w$data != 0
      free(w$data ## i64)
    if w$seen != 0
      free(w$seen ## i64)
    free(cpath)
    return 1

  payload_sz = w$size - 32
  chk = w_rt_hash_wyhash((w$data ## i64) + 32, payload_sz ## i64) ## u64
  raw_store_u64(w$data ## i64, 16, payload_sz)
  raw_store_u64(w$data ## i64, 24, chk)

  st = WCompilerArenasState.at(__arenas_state())
  seq = st$core_cache_seq
  st$core_cache_seq = seq + 1
  sfx_wv = w_str_concat(w_str_concat(w_str_concat(wvalue_bits(".tmp."), w_int_to_s_fast(getpid())), wvalue_bits(".")), w_int_to_s_fast(seq ## i64))
  slen = __str_bytes_view(sfx_wv, sbuf)
  ctmp = malloc(plen + slen + 1) ## i64
  if plen > 0
    memcpy(ctmp, cpath, plen)
  memcpy(ctmp + plen, ptr_load_u64(sbuf) ## i64, slen)
  raw_store_u8(ctmp, plen + slen, 0)

  raw_store_u32(op_buf, 0, 0x0000_6277)
  fp = fopen(ctmp, op_buf) ## i64
  ok = fp != 0
  if ok && (fwrite(w$data ## i64, 1, w$size ## i64, fp) ## u64) != w$size
    ok = false
  if ok && fflush(fp) != 0
    ok = false
  if fp != 0 && fclose(fp) != 0
    ok = false
  if ok && rename(ctmp, cpath) != 0
    ok = false
  if !ok
    unlink(ctmp)
  free(ctmp)
  free(cpath)
  if w$data != 0
    free(w$data ## i64)
  if w$seen != 0
    free(w$seen ## i64)
  ok ? 2 : 1

fn __core_cache_read_impl(path_val, old_fid, new_fid) (i64, i32, i32) i64
  sbuf = stack_alloc(128)
  plen = __str_bytes_view(path_val, sbuf)
  cpath = malloc(plen + 1) ## i64
  if plen > 0
    memcpy(cpath, ptr_load_u64(sbuf) ## i64, plen)
  raw_store_u8(cpath, plen, 0)
  op_buf = sbuf + 96
  raw_store_u64(op_buf, 0, 0x6C69_665F_6461_6572)
  raw_store_u32(op_buf, 8, 0x0000_0065)
  w_sandbox_gate(op_buf, cpath)

  fd = __ll_open2(cpath, 0)
  free(cpath)
  if fd < 0
    return 0
  fsz = lseek(fd, 0, 2) ## i64
  if fsz < 32 || fsz > 0x4000_0000
    close(fd)
    return 0
  lseek(fd, 0, 0)
  sz = fsz ## u64
  data = 0 ## i64
  mapped = false
  raw_store_u64(op_buf, 0, 0x4E45_5453_474E_5554)
  raw_store_u64(op_buf, 8, 0x4D5F_4850_4152_475F)
  raw_store_u32(op_buf, 16, 0x0050_414D)
  mtog = getenv(op_buf) ## i64
  if mtog == 0 || raw_load_u8(mtog, 0) != 48
    mp = mmap(0, fsz, 1, 2, fd, 0)
    if mp != -1 && mp != 0
      data = mp
      mapped = true
  if !mapped
    data = malloc(fsz) ## i64
    rd = 0 ## i64
    while rd < fsz
      got = read(fd, data + rd, fsz - rd) ## i64
      if got <= 0
        break
      rd += got
    if rd != fsz
      close(fd)
      free(data)
      return 0
  close(fd)

  payload_sz = sz - 32
  if raw_load_u64(data, 0) != 0x0031_4552_4F43_5754 || raw_load_u32(data, 8) != 0x0407_E958 || raw_load_u32(data, 12) != 0x0102_0304 || raw_load_u64(data, 16) != payload_sz || raw_load_u64(data, 24) != (w_rt_hash_wyhash(data + 32, payload_sz ## i64) ## u64)
    if mapped
      munmap(data, fsz)
    else
      free(data)
    return 0

  r_addr = sbuf + 16
  memset(r_addr, 0, 80)
  r = WCoreGraphReaderView.at(r_addr)
  r$data = data ## u64
  r$size = sz
  r$off = 32
  r$loc_old_file_id = old_fid
  r$loc_new_file_id = new_fid
  if sz >= 4096
    r$sym_cache = calloc(1024, 32) ## u64
    r$str_cache = calloc(2048, 32) ## u64
  val = __cg_read_val(r_addr, 0)
  if r$failed != 0 || r$off != r$size
    val = 0 ## i64
  if r$sym_cache != 0
    free(r$sym_cache ## i64)
  if r$str_cache != 0
    free(r$str_cache ## i64)
  if r$refs != 0
    free(r$refs ## i64)
  if mapped
    munmap(data, fsz)
  else
    free(data)
  val

fn w_core_cache_read(path_val) (i64) i64
  Tungsten.export!("w_core_cache_read")
  __core_cache_read_impl(path_val, 0 ## i32, 0 ## i32)

fn w_core_cache_read_rebase_locations(path_val, old_file_id_v, new_file_id_v) (i64, i64, i64) i64
  Tungsten.export!("w_core_cache_read_rebase_locations")
  if !__wv_is_int?(old_file_id_v) || !__wv_is_int?(new_file_id_v)
    return 0
  ofid = __wv_as_int(old_file_id_v)
  nfid = __wv_as_int(new_file_id_v)
  if ofid < 1 || ofid > 0x3FFF || nfid < 1 || nfid > 0x3FFF
    return 0
  __core_cache_read_impl(path_val, ofid ## i32, nfid ## i32)

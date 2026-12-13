//-----------------------------------------------------------------------------
// i2c_ral_policy.svh -- which registers may be touched by which kind of test.
//
// Every list here is a decision taken from RTL evidence, not taste:
//   docs/04_guide_crosscheck.md  (guide section 36 + observations O1/O2/O6)
//   docs/01_rtl_analysis.md      (register map, F5-F7, register side effects)
//   scripts/precheck/            (executed proof of the side effects)
//
// The register names are the ones used in i2c_reg_block (upper case, as in the
// guide).  A sequence asks this class instead of hard-coding "skip register X".
// Lists are filled lazily: SystemVerilog does not allow a static queue
// initialiser with an assignment pattern on every tool, so init() builds them
// once on first use.
//-----------------------------------------------------------------------------
`ifndef I2C_RAL_POLICY_SVH
`define I2C_RAL_POLICY_SVH

class i2c_ral_policy;

  // 1. Registers with a bus side effect, a pulse interface or a live readback.
  //    Never driven by the generic register walk, bit bash or reset sequence:
  //    one access mutates a FIFO, latches events, drives the pads or starts the
  //    recovery sequencer.
  static string no_reg_tests[$];
  // 2. Excluded from the bit bash only: read-only, pad-driving, or the readback
  //    is hardware state instead of the value that was written.
  static string no_bit_bash[$];
  // 3. The reset test must not read these (X before the first push, O6).
  static string no_reset_read[$];
  // 4. Verified plain-flop storage -> backdoor poke is safe (configuration).
  static string bd_poke_ok[$];
  // 5. Hardware-owned state -> backdoor peek only.
  static string bd_peek_ok[$];
  // 6. Pure storage: write V, read back V (mirror / predictor walk).
  static string plain_rw[$];

  static bit initialised = 1'b0;

  static function void init();
    if (initialised) return;
    initialised = 1'b1;

    no_reg_tests = '{
      "INTR_STATE",         // W1C: a generic write clears latched events
      "INTR_TEST",          // latches interrupts on purpose
      "ALERT_TEST",         // write-only stub
      "RDATA",              // read pops the RX FIFO
      "FDATA",              // write pushes the FMT FIFO
      "FIFO_CTRL",          // write flushes a FIFO
      "ACQDATA",            // read pops the ACQ FIFO
      "TXDATA",             // write pushes the TX FIFO
      "TARGET_NACK_COUNT",  // read clears the counter (RC)
      "TARGET_ACK_CTRL",    // write is a pulse gated by ACK_CTRL_STRETCH
      "BUS_RECOVERY"        // write triggers the recovery sequencer
    };

    no_bit_bash = '{
      "STATUS", "HOST_FIFO_STATUS", "TARGET_FIFO_STATUS", "VAL", "OVRD",
      "ACQ_FIFO_NEXT_DATA", "CONTROLLER_EVENTS", "TARGET_EVENTS", "IP_VERSION",
      "INTR_STATE", "INTR_TEST", "ALERT_TEST", "RDATA", "FDATA", "FIFO_CTRL",
      "ACQDATA", "TXDATA", "TARGET_NACK_COUNT", "TARGET_ACK_CTRL",
      "BUS_RECOVERY"
    };

    no_reset_read = '{"RDATA", "ACQDATA"};

    bd_poke_ok = '{
      "INTR_ENABLE", "CTRL", "HOST_FIFO_CONFIG", "TARGET_FIFO_CONFIG", "OVRD",
      "TIMING0", "TIMING1", "TIMING2", "TIMING3", "TIMING4", "TIMEOUT_CTRL",
      "TARGET_ID", "HOST_TIMEOUT_CTRL", "TARGET_TIMEOUT_CTRL",
      "HOST_NACK_HANDLER_TIMEOUT", "EXT_CTRL", "TARGET_ID10"
    };

    bd_peek_ok = '{"TARGET_NACK_COUNT"};

    plain_rw = '{
      "INTR_ENABLE", "CTRL", "HOST_FIFO_CONFIG", "TARGET_FIFO_CONFIG", "OVRD",
      "TIMING0", "TIMING1", "TIMING2", "TIMING3", "TIMING4", "TARGET_ID",
      "HOST_TIMEOUT_CTRL", "TARGET_TIMEOUT_CTRL", "HOST_NACK_HANDLER_TIMEOUT",
      "EXT_CTRL", "TARGET_ID10"
    };
  endfunction

  static function bit in_list(input string q[$], input string s);
    foreach (q[i]) if (q[i] == s) return 1'b1;
    return 1'b0;
  endfunction

  static function string list2str(input string q[$]);
    string r = "";
    foreach (q[i]) r = {r, (i == 0) ? "" : ", ", q[i]};
    return r;
  endfunction

  static function bit reg_test_excluded(string reg_name);
    init();
    return in_list(no_reg_tests, reg_name);
  endfunction

  static function bit bit_bash_excluded(string reg_name);
    init();
    return in_list(no_bit_bash, reg_name);
  endfunction

  static function bit reset_read_excluded(string reg_name);
    init();
    return in_list(no_reset_read, reg_name);
  endfunction

  static function bit poke_allowed(string reg_name);
    init();
    return in_list(bd_poke_ok, reg_name);
  endfunction

  static function bit peek_allowed(string reg_name);
    init();
    return in_list(bd_peek_ok, reg_name) || in_list(bd_poke_ok, reg_name);
  endfunction

  static function bit plain_rw_allowed(string reg_name);
    init();
    return in_list(plain_rw, reg_name);
  endfunction

  //---------------------------------------------------------------------------
  // Bits that exist and hold storage: the readback of a write must equal
  // (value & writable_mask).  Reserved bits are not modelled and read 0.
  //---------------------------------------------------------------------------
  static function uvm_reg_data_t writable_mask(string reg_name);
    case (reg_name)
      "INTR_ENABLE":               return 32'h0000_7FFF;
      "CTRL":                      return 32'h0000_007F;
      "HOST_FIFO_CONFIG":          return 32'h0FFF_0FFF;
      "TARGET_FIFO_CONFIG":        return 32'h0FFF_0FFF;
      "OVRD":                      return 32'h0000_0007;
      "TIMING0":                   return 32'h1FFF_1FFF;
      "TIMING1":                   return 32'h01FF_03FF;
      "TIMING2":                   return 32'h1FFF_1FFF;
      "TIMING3":                   return 32'h1FFF_01FF;
      "TIMING4":                   return 32'h1FFF_1FFF;
      "TIMEOUT_CTRL":              return 32'hFFFF_FFFF;
      "TARGET_ID":                 return 32'h0FFF_FFFF;
      "HOST_TIMEOUT_CTRL":         return 32'h000F_FFFF;
      "TARGET_TIMEOUT_CTRL":       return 32'hFFFF_FFFF;
      "HOST_NACK_HANDLER_TIMEOUT": return 32'hFFFF_FFFF;
      "EXT_CTRL":                  return 32'h0000_007F;
      "TARGET_ID10":               return 32'h0000_03FF;
      default:                     return 32'h0000_0000;
    endcase
  endfunction

  // Bits whose readback is defined by the RTL.  Used to check that reserved
  // bits read 0 (O1-safe: the RTL muxes whole fields, nothing else is set).
  static function uvm_reg_data_t readable_mask(string reg_name);
    case (reg_name)
      "INTR_STATE":                return 32'h0000_7FFF;
      "INTR_ENABLE":               return 32'h0000_7FFF;
      "CTRL":                      return 32'h0000_007F;
      "STATUS":                    return 32'h0000_07FF;
      "HOST_FIFO_CONFIG":          return 32'h0FFF_0FFF;
      "TARGET_FIFO_CONFIG":        return 32'h0FFF_0FFF;
      "HOST_FIFO_STATUS":          return 32'h0FFF_0FFF;
      "TARGET_FIFO_STATUS":        return 32'h0FFF_0FFF;
      "OVRD":                      return 32'h0000_0007;
      "VAL":                       return 32'hFFFF_FFFF;
      "TIMING0":                   return 32'h1FFF_1FFF;
      "TIMING1":                   return 32'h01FF_03FF;
      "TIMING2":                   return 32'h1FFF_1FFF;
      "TIMING3":                   return 32'h1FFF_01FF;
      "TIMING4":                   return 32'h1FFF_1FFF;
      "TIMEOUT_CTRL":              return 32'hFFFF_FFFF;
      "TARGET_ID":                 return 32'h0FFF_FFFF;
      "TARGET_NACK_COUNT":         return 32'h0000_00FF;
      "TARGET_ACK_CTRL":           return 32'h0000_01FF;   // nack[31] is WO, reads 0
      "ACQ_FIFO_NEXT_DATA":        return 32'h0000_00FF;
      "HOST_TIMEOUT_CTRL":         return 32'h000F_FFFF;
      "TARGET_TIMEOUT_CTRL":       return 32'hFFFF_FFFF;
      "HOST_NACK_HANDLER_TIMEOUT": return 32'hFFFF_FFFF;
      "CONTROLLER_EVENTS":         return 32'h0000_000F;
      "TARGET_EVENTS":             return 32'h0000_0007;
      "EXT_CTRL":                  return 32'h0000_007F;
      "TARGET_ID10":               return 32'h0000_03FF;
      "BUS_RECOVERY":              return 32'h0000_000E;
      "IP_VERSION":                return 32'hFFFF_FFFF;
      default:                     return 32'hFFFF_FFFF;
    endcase
  endfunction

endclass

`endif // I2C_RAL_POLICY_SVH

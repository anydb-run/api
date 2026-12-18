///|
/// Single OS platform dispatch point for `hio/sys`.
/// Uses `#cfg(platform="windows")` / `#cfg(not(platform="windows"))` (MoonBit 1.0 RC2
/// compile-time platform cfg) plus C host detection (`is_host()`) for Linux vs macOS.
/// No other file in `hio/sys` contains OS dispatch.

///|
priv struct OsOps {
  cpu_count : () -> Int32
  pin_current_cpu : (Int32) -> Bool
  init_signals : () -> Unit
  poll_signal_code : () -> Int32
  signal_read_fd : () -> Int32
  sd_notify : (String) -> Unit
  uds_bind : (String) -> Int32
  uds_accept_send_fd : (Int32, Int32) -> Int32
  uds_poll_ack : (Int32) -> Int32
  uds_connect : (String) -> Int32
  uds_poll_recv_fd : (Int32) -> Int32
  uds_send_ack : (Int32) -> Int32
  unlink_path : (String) -> Int32
  fd_close : (Int32) -> Int32
  bind_raw_fd : (String, Int32, Bool) -> Int32
  local_port_fd : (Int32) -> Int32
  wrap_listener_fd : (&@trait.IoDriver, Int32) -> &@trait.Listener raise @trait.IoError
  poll_fd : async (&@trait.IoDriver, Int32, Int32) -> Int32 raise @trait.IoError
  ktls_probe : () -> Bool
  spawn_workers : (
    String,
    Int32,
    Int32,
    @trait.DriverCfg,
    @trait.SockCfg,
    @trait.Placement,
    &@trait.Platform,
    async (&@trait.Listener, Int32, @trait.CpuInfo) -> Unit,
  ) -> Unit raise
}

///|
#cfg(not(platform="windows"))
pub fn default_platform() -> &@trait.Platform {
  if @linux.is_host() {
    @linux.LinuxPlatform::new() as &@trait.Platform
  } else {
    @mac.MacPlatform::new() as &@trait.Platform
  }
}

///|
#cfg(platform="windows")
pub fn default_platform() -> &@trait.Platform {
  @win.WinPlatform::new() as &@trait.Platform
}

///|
#cfg(not(platform="windows"))
fn posix_spawn_workers(
  host : String,
  port : Int32,
  workers : Int32,
  cfg : @trait.DriverCfg,
  sock_cfg : @trait.SockCfg,
  placement : @trait.Placement,
  plat : &@trait.Platform,
  run_worker : (Int32, Int32, @trait.CpuInfo) -> Unit raise,
  bind_shared : () -> Int32 raise @trait.IoError,
  worker_body : (Int32, Int32, @trait.CpuInfo) -> Unit,
) -> Unit raise {
  ignore((host, port, cfg, placement))
  let topo = plat.probe_topo()
  let cores = topo.select_cores(workers, placement)
  let use_reuseport = sock_cfg.reuse_port && port > 0
  let shared_fd : Int32 = if !use_reuseport { bind_shared() } else { -1 }
  let pids : Array[Int32] = []
  for i in 0..<workers {
    let pid = @posix.fork_process()
    if pid < 0 {
      for p in pids {
        let _ = @posix.kill_pid(p, 15)
        let _ = @posix.wait_pid(p)
      }
      if shared_fd >= 0 {
        let _ = @posix.fd_close(shared_fd)
      }
      raise @trait.IoError::IoError(
        kind=Other,
        code=-1,
        msg="fork() failed in run_workers",
      )
    }
    if pid == 0 {
      let cpu : @trait.CpuInfo = if cores.is_empty() {
        { id: 0, kind: Perf, numa: NumaId(0), smt_group: 0, }
      } else {
        cores[i % cores.length()]
      }
      ignore(topo.pin_current(cpu))
      worker_body(shared_fd, i, cpu)
      @posix.exit_process(0)
    } else {
      pids.push(pid)
    }
  }
  ignore(run_worker)
  if shared_fd >= 0 {
    let _ = @posix.fd_close(shared_fd)
  }
  let mut first_fail : Int32? = None
  for p in pids {
    let st = @posix.wait_pid(p)
    if st != 0 && first_fail is None {
      first_fail = Some(st)
    }
  }
  if first_fail is Some(st) {
    raise @trait.IoError::IoError(
      kind=Other,
      code=st,
      msg="worker exited with status \{st}",
    )
  }
}

///|
#cfg(not(platform="windows"))
fn make_linux_ops() -> OsOps {
  {
    cpu_count: () => @linux.cpu_count(),
    pin_current_cpu: id => @linux.pin_current_cpu(id),
    init_signals: () => @posix.init_signals(),
    poll_signal_code: () => @posix.poll_signal_code(),
    signal_read_fd: () => @posix.signal_read_fd(),
    sd_notify: s => @posix.sd_notify(s),
    uds_bind: p => @posix.uds_bind(p),
    uds_accept_send_fd: (u, l) => @posix.uds_accept_send_fd(u, l),
    uds_poll_ack: c => @posix.uds_poll_ack(c),
    uds_connect: p => @posix.uds_connect(p),
    uds_poll_recv_fd: c => @posix.uds_poll_recv_fd(c),
    uds_send_ack: c => @posix.uds_send_ack(c),
    unlink_path: p => @posix.unlink_path(p),
    fd_close: fd => @posix.fd_close(fd),
    bind_raw_fd: (host, port, reuse_port) => {
      let cfg : @trait.SockCfg = { ..@trait.SockCfg::default(), reuse_port, }
      @posix.tcp_listen_raw(host, port, cfg) catch {
        _ => -1
      }
    },
    local_port_fd: fd => @posix.tcp_local_port_raw(fd),
    wrap_listener_fd: (driver, fd) => {
      @linux.LinuxTcpListener::wrap_driver(driver, fd) as &@trait.Listener
    },
    poll_fd: (driver, fd, events) => @linux.poll_driver_fd(driver, fd, events),
    ktls_probe: () => @linux.ktls_probe(),
    spawn_workers: (
      host,
      port,
      workers,
      cfg,
      sock_cfg,
      placement,
      plat,
      worker_fn,
    ) => {
      posix_spawn_workers(
        host,
        port,
        workers,
        cfg,
        sock_cfg,
        placement,
        plat,
        (_, _, _) => (),
        () => @posix.tcp_listen_raw(host, port, sock_cfg),
        (shared_fd, i, cpu) => {
          let drv = @linux.LinuxDriver::new(cfg) catch {
            _ => {
              @posix.exit_process(1)
              abort("unreachable")
            }
          }
          let listener : &@trait.Listener = if shared_fd >= 0 {
            @linux.LinuxTcpListener::from_raw_fd(drv, shared_fd)
            as &@trait.Listener
          } else {
            (@linux.LinuxTcpListener::bind(drv, host, port, sock_cfg) catch {
              _ => {
                drv.close()
                @posix.exit_process(1)
                abort("unreachable")
              }
            })
            as &@trait.Listener
          }
          let dialer = @linux.LinuxDialer::new(drv) as &@trait.Dialer
          let driver = drv as &@trait.IoDriver
          run_driver_with_hooks(plat, driver, dialer, () => {
            worker_fn(listener, i, cpu)
          }) catch {
            _ => {
              listener.close()
              driver.close()
              @posix.exit_process(1)
            }
          }
          listener.close()
          driver.close()
        },
      )
    },
  }
}

///|
#cfg(not(platform="windows"))
fn make_mac_ops() -> OsOps {
  {
    cpu_count: () => @mac.cpu_count(),
    pin_current_cpu: id => @mac.pin_current_cpu(id),
    init_signals: () => @posix.init_signals(),
    poll_signal_code: () => @posix.poll_signal_code(),
    signal_read_fd: () => @posix.signal_read_fd(),
    sd_notify: s => @posix.sd_notify(s),
    uds_bind: p => @posix.uds_bind(p),
    uds_accept_send_fd: (u, l) => @posix.uds_accept_send_fd(u, l),
    uds_poll_ack: c => @posix.uds_poll_ack(c),
    uds_connect: p => @posix.uds_connect(p),
    uds_poll_recv_fd: c => @posix.uds_poll_recv_fd(c),
    uds_send_ack: c => @posix.uds_send_ack(c),
    unlink_path: p => @posix.unlink_path(p),
    fd_close: fd => @posix.fd_close(fd),
    bind_raw_fd: (host, port, reuse_port) => {
      let cfg : @trait.SockCfg = { ..@trait.SockCfg::default(), reuse_port, }
      @posix.tcp_listen_raw(host, port, cfg) catch {
        _ => -1
      }
    },
    local_port_fd: fd => @posix.tcp_local_port_raw(fd),
    wrap_listener_fd: (driver, fd) => {
      @mac.MacTcpListener::wrap_driver(driver, fd) as &@trait.Listener
    },
    poll_fd: (driver, fd, events) => @mac.poll_driver_fd(driver, fd, events),
    ktls_probe: () => false,
    spawn_workers: (
      host,
      port,
      workers,
      cfg,
      sock_cfg,
      placement,
      plat,
      worker_fn,
    ) => {
      posix_spawn_workers(
        host,
        port,
        workers,
        cfg,
        sock_cfg,
        placement,
        plat,
        (_, _, _) => (),
        () => @posix.tcp_listen_raw(host, port, sock_cfg),
        (shared_fd, i, cpu) => {
          let drv = @mac.MacDriver::new(cfg) catch {
            _ => {
              @posix.exit_process(1)
              abort("unreachable")
            }
          }
          let listener : &@trait.Listener = if shared_fd >= 0 {
            @mac.MacTcpListener::from_raw_fd(drv, shared_fd) as &@trait.Listener
          } else {
            (@mac.MacTcpListener::bind(drv, host, port, sock_cfg) catch {
              _ => {
                drv.close()
                @posix.exit_process(1)
                abort("unreachable")
              }
            })
            as &@trait.Listener
          }
          let dialer = @mac.MacDialer::new(drv) as &@trait.Dialer
          let driver = drv as &@trait.IoDriver
          run_driver_with_hooks(plat, driver, dialer, () => {
            worker_fn(listener, i, cpu)
          }) catch {
            _ => {
              listener.close()
              driver.close()
              @posix.exit_process(1)
            }
          }
          listener.close()
          driver.close()
        },
      )
    },
  }
}

///|
#cfg(not(platform="windows"))
fn make_os_ops() -> OsOps {
  if @linux.is_host() {
    make_linux_ops()
  } else {
    make_mac_ops()
  }
}

///|
#cfg(platform="windows")
fn make_os_ops() -> OsOps {
  {
    cpu_count: () => @win.cpu_count(),
    pin_current_cpu: id => @win.pin_current_cpu(id),
    init_signals: () => @win.init_signals(),
    poll_signal_code: () => @win.poll_signal_code(),
    signal_read_fd: () => -1,
    sd_notify: _s => (),
    uds_bind: _p => -1,
    uds_accept_send_fd: (_u, _l) => -1,
    uds_poll_ack: _c => -1,
    uds_connect: _p => -1,
    uds_poll_recv_fd: _c => -1,
    uds_send_ack: _c => -1,
    unlink_path: _p => -1,
    fd_close: fd => @win.sock_close(fd.to_int64()),
    bind_raw_fd: (_host, _port, _reuse_port) => -1,
    local_port_fd: _fd => -1,
    wrap_listener_fd: (_driver, _fd) => {
      raise @trait.IoError::IoError(
        kind=Unsupported,
        code=-1,
        msg="raw fd listener unsupported on Windows",
      )
    },
    poll_fd: (_driver, _fd, _events) => {
      raise @trait.IoError::IoError(
        kind=Unsupported,
        code=-1,
        msg="poll_fd unsupported on Windows IOCP",
      )
    },
    ktls_probe: () => false,
    spawn_workers: (
      host,
      port,
      workers,
      cfg,
      sock_cfg,
      placement,
      plat,
      worker_fn,
    ) => {
      let widx = @win.worker_index()
      if widx >= 0 {
        let cpu_id = @win.worker_cpu()
        let topo = plat.probe_topo()
        let mut chosen : @trait.CpuInfo = {
          id: if cpu_id >= 0 {
            cpu_id
          } else {
            0
          },
          kind: Perf,
          numa: NumaId(0),
          smt_group: 0,
        }
        for c in topo.allowed_cpus() {
          if c.id == cpu_id {
            chosen = c
            break
          }
        }
        ignore(topo.pin_current(chosen))
        let drv = @win.WinDriver::new(cfg)
        let sock = @win.worker_inherit_listen_sock()
        let listener : &@trait.Listener = if sock >= 0L {
          @win.WinTcpListener::from_raw_socket(drv, sock) as &@trait.Listener
        } else {
          @win.WinTcpListener::bind(drv, host, port, sock_cfg)
          as &@trait.Listener
        }
        let dialer = @win.WinDialer::new(drv) as &@trait.Dialer
        let driver = drv as &@trait.IoDriver
        run_driver_with_hooks(plat, driver, dialer, () => {
          worker_fn(listener, widx, chosen)
        }) catch {
          _ => {
            listener.close()
            driver.close()
            @win.exit_process(1)
          }
        }
        listener.close()
        driver.close()
        @win.exit_process(0)
        return
      }

      let topo = plat.probe_topo()
      let cores = topo.select_cores(workers, placement)
      let tmp_drv = @win.WinDriver::new(cfg)
      let master_l = @win.WinTcpListener::bind(tmp_drv, host, port, sock_cfg)
      let lsock = master_l.raw_socket()
      let handles : Array[Int64] = []
      for i in 0..<workers {
        let cpu : @trait.CpuInfo = if cores.is_empty() {
          { id: 0, kind: Perf, numa: NumaId(0), smt_group: 0, }
        } else {
          cores[i % cores.length()]
        }
        let (h, _pid) = @win.spawn_worker_process(i, cpu.id, lsock)
        if h < 0L {
          master_l.close()
          tmp_drv.close()
          for prev_h in handles {
            let _ = @win.wait_process(prev_h)
          }
          raise @trait.IoError::IoError(
            kind=Other,
            code=-1,
            msg="CreateProcessW failed in run_workers",
          )
        }
        handles.push(h)
      }
      master_l.close()
      tmp_drv.close()
      let mut first_fail : Int32? = None
      for h in handles {
        let st = @win.wait_process(h)
        if st != 0 && first_fail is None {
          first_fail = Some(st)
        }
      }
      if first_fail is Some(st) {
        raise @trait.IoError::IoError(
          kind=Other,
          code=st,
          msg="worker exited with status \{st}",
        )
      }
    },
  }
}

///|
let os_ops : OsOps = make_os_ops()

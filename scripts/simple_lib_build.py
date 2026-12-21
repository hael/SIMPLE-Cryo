#!/usr/bin/env python3
"""Build SIMPLE's library archive from CMake's compile commands, the Fortran interfaces first.

The library's sources are described to CMake by a target it never builds (src/CMakeLists.txt); this script, run by the
custom target that stands in for the library, compiles them and writes the archive. With the Make generator a Fortran
object waits until every module it imports has been compiled in full, so the clean build is as long as the longest
chain of imports. Here a module's interface is compiled on its own first (`-fsyntax-only` writes the same module
files), and every object compiles as soon as the interfaces it reads exist. The objects are the ones make compiles.

A rebuild compiles a source again when its compile command, its text or an included file changed, or when a module
file it reads changed. gfortran leaves a module file untouched when its content is the same, so a body edit compiles
one source and an interface edit reaches the sources that read the changed module, as with make.

With few cores the front end compiled twice costs more than the waiting it removes, and the interfaces are not
compiled apart: one compile a source, in the order of the longest chain behind it.

Python 3.7 and the standard library only.
"""
import argparse
import collections
import hashlib
import heapq
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import time

STATE_VERSION = 1
TWO_PHASE_MIN_JOBS = 20      # below this many jobs one compile a source is faster (measured at 12 and 24 jobs)
FORTRAN_EXT = ('.f90', '.f08', '.f', '.f95', '.f03')

USE_RE = re.compile(r'^\s*use\b\s*(,\s*(intrinsic|non_intrinsic)\s*)?(::)?\s*([a-z_]\w*)', re.I)
MODULE_RE = re.compile(r'^\s*module\s+([a-z_]\w*)\s*(!.*)?$', re.I)
SUBMODULE_RE = re.compile(r'^\s*submodule\s*\(\s*([a-z_]\w*)\s*(:\s*([a-z_]\w*)\s*)?\)\s*([a-z_]\w*)', re.I)
INCLUDE_RE = re.compile(r'''^\s*(#\s*include|include)\s*["']([^"']+)["']''', re.I)
FILENAME_RE = re.compile(r'\\?\$\(notdir \\?\$<\)')
TOKEN_RE = re.compile(r'''(?:[^\s'"\\]+|\\.|'[^']*'|"(?:\\.|[^"\\])*")+''')


def split_command(cmd):
    """shlex.split, for a CMake compile command; shlex itself takes two seconds over the library's commands."""
    out = []
    for tok in TOKEN_RE.findall(cmd):
        out.append(shlex.split(tok)[0] if ('"' in tok or "'" in tok or '\\' in tok) else tok)
    return out


def log(msg):
    sys.stdout.write(msg + '\n')
    sys.stdout.flush()


# ---- the machine --------------------------------------------------------------------------------------------------
def physical_cores():
    """Cores, not hardware threads: two compiles on the two threads of one core each run slower."""
    n = None
    if sys.platform == 'darwin':
        try:
            n = int(subprocess.check_output(['sysctl', '-n', 'hw.physicalcpu']).strip())
        except (OSError, ValueError, subprocess.CalledProcessError):
            n = None
    else:
        try:
            cores, phys = set(), '0'
            with open('/proc/cpuinfo') as fh:
                for line in fh:
                    if line.startswith('physical id'):
                        phys = line.split(':', 1)[1].strip()
                    elif line.startswith('core id'):
                        cores.add((phys, line.split(':', 1)[1].strip()))
            n = len(cores) or None
        except OSError:
            n = None
    avail = len(os.sched_getaffinity(0)) if hasattr(os, 'sched_getaffinity') else (os.cpu_count() or 1)
    return max(1, min(n or avail, avail))


def make_jobs(makeflags):
    """The -j of the make that runs this script, from MAKEFLAGS ('' when make runs serially or none runs it)."""
    m = re.search(r'(?:^|\s)-?j\s*(\d+)\b', makeflags or '')
    return int(m.group(1)) if m else None


def job_count(requested):
    cores = physical_cores()
    if requested:
        return max(1, min(requested, cores))
    env = os.environ.get('SIMPLE_BUILD_JOBS')
    if env and env.isdigit():
        return max(1, min(int(env), cores))
    mj = make_jobs(os.environ.get('MAKEFLAGS'))
    return max(1, min(mj, cores)) if mj else cores


# ---- scanning -----------------------------------------------------------------------------------------------------
class Scan(object):
    """What one source provides and reads, from its text and the files it includes."""

    def __init__(self, provides, submodule, uses, includes):
        self.provides = provides      # module names, and 'ancestor@name' for a submodule
        self.submodule = submodule    # (ancestor, parent or None) for a submodule, else None
        self.uses = uses              # module names imported by `use`, intrinsic ones left out
        self.includes = includes      # resolved paths of the files it includes


def scan_text(lines):
    provides, uses, incs, submodule = [], [], [], None
    for line in lines:
        m = MODULE_RE.match(line)
        if m:
            provides.append(m.group(1).lower())
            continue
        m = SUBMODULE_RE.match(line)
        if m:
            anc, parent, name = m.group(1).lower(), m.group(3), m.group(4).lower()
            submodule = (anc, parent.lower() if parent else None)
            provides.append(anc + '@' + name)
            continue
        m = USE_RE.match(line)
        if m:
            if (m.group(2) or '').lower() != 'intrinsic':
                uses.append(m.group(4).lower())
            continue
        m = INCLUDE_RE.match(line)
        if m:
            incs.append(m.group(2))
    return provides, submodule, uses, incs


def read_text(path):
    with open(path, encoding='utf-8', errors='replace') as fh:
        return fh.read()


def read_lines(path):
    with open(path, encoding='utf-8', errors='replace') as fh:
        return fh.readlines()


def resolve_include(name, src_dir, inc_dirs):
    for d in [src_dir] + inc_dirs:
        p = os.path.join(d, name)
        if os.path.isfile(p):
            return os.path.normpath(p)
    return None


def scan_source(path, inc_dirs):
    provides, submodule, uses, names = scan_text(read_lines(path))
    includes, seen = [], set()
    todo = [(n, os.path.dirname(path)) for n in names]
    while todo:
        n, d = todo.pop()
        p = resolve_include(n, d, inc_dirs)
        if p is None or p in seen:
            continue
        seen.add(p)
        includes.append(p)
        _, _, u, more = scan_text(read_lines(p))
        uses.extend(u)
        todo.extend((m, os.path.dirname(p)) for m in more)
    return Scan(provides, submodule, sorted(set(uses)), sorted(includes))


# ---- compile commands ---------------------------------------------------------------------------------------------
class Source(object):
    def __init__(self, entry, objdir, outdir):
        self.file = os.path.normpath(entry['file'])
        self.cwd = entry['directory']
        argv = entry['arguments'] if 'arguments' in entry else split_command(entry['command'])
        self.fortran = self.file.lower().endswith(FORTRAN_EXT)
        base = os.path.basename(self.file)
        args, obj, moddir, inc = [], None, None, []
        i = 0
        while i < len(argv):
            a = argv[i]
            if a == '-o':
                obj = argv[i + 1]
                i += 2
                continue
            if a == '-J':
                moddir = argv[i + 1]
                i += 2
                continue
            if a.startswith('-J'):
                moddir = a[2:]
                i += 1
                continue
            if a.startswith('-I') and len(a) > 2:
                inc.append(os.path.normpath(os.path.join(self.cwd, a[2:])))
            elif a == '-I':
                inc.append(os.path.normpath(os.path.join(self.cwd, argv[i + 1])))
            args.append(FILENAME_RE.sub(base, a))
            i += 1
        if obj is None:
            raise SystemExit('simple_lib_build: no -o in the compile command of %s' % self.file)
        obj = os.path.normpath(os.path.join(self.cwd, obj))
        self.rel = os.path.relpath(obj, objdir)
        if self.rel.startswith('..'):
            raise SystemExit('simple_lib_build: %s is outside %s' % (obj, objdir))
        self.obj = os.path.join(outdir, 'obj', self.rel)
        self.moddir = os.path.normpath(os.path.join(self.cwd, moddir)) if moddir else None
        self.args = args              # without -o and -J
        self.inc_dirs = inc
        self.scan = None
        self.key = None

    def command(self, kind, jdir, launcher):
        argv = list(launcher) + list(self.args)
        if self.fortran:
            argv.append('-J' + jdir)
        if kind == 'ifc':
            argv.append('-fsyntax-only')
        else:
            argv += ['-o', self.obj]
        return argv


def file_sha(path, stats, new_stats):
    st = os.stat(path)
    tok = [st.st_mtime_ns, st.st_size]
    old = stats.get(path)
    if old and old[:2] == tok:
        sha = old[2]
    else:
        h = hashlib.sha1()
        with open(path, 'rb') as fh:
            h.update(fh.read())
        sha = h.hexdigest()
    new_stats[path] = tok + [sha]
    return sha


def mod_token(path):
    """A module file's version. gfortran rewrites a module file only when its content changes, and then as a new file
    renamed into place: the inode changes with the time stamps, also where those are coarse."""
    try:
        st = os.stat(path)
    except OSError:
        return None
    return '%d:%d:%d:%d' % (st.st_ino, st.st_mtime_ns, st.st_ctime_ns, st.st_size)


# ---- the build ----------------------------------------------------------------------------------------------------
class Build(object):
    def __init__(self, a):
        self.a = a
        self.state_file = os.path.join(a.state, 'state.json')
        self.state = self.load_state()
        entries = json.loads(read_text(os.path.join(a.build, 'compile_commands.json')))
        objdir = os.path.normpath(a.objects)
        srcs = []
        for e in entries:
            if objdir + os.sep in os.path.normpath(os.path.join(e['directory'], self._out(e))):
                srcs.append(Source(e, objdir, a.state))
        if not srcs:
            raise SystemExit('simple_lib_build: no compile command writes into %s (configure again)' % objdir)
        self.srcs = sorted(srcs, key=lambda s: s.rel)
        mods = set(s.moddir for s in self.srcs if s.fortran)
        if len(mods) != 1:
            raise SystemExit('simple_lib_build: expected one module directory, found %s' % sorted(mods))
        self.moddir = mods.pop()
        self.launch = {'f': shlex.split(a.launcher_fortran.replace(';', ' ')) if a.launcher_fortran else [],
                       'c': shlex.split(a.launcher_c.replace(';', ' ')) if a.launcher_c else [],
                       'cxx': shlex.split(a.launcher_cxx.replace(';', ' ')) if a.launcher_cxx else []}
        self.jobs = job_count(a.jobs)
        mode = a.mode if a.mode != 'auto' else ('two' if self.jobs >= TWO_PHASE_MIN_JOBS else 'one')
        self.two = mode == 'two'

    @staticmethod
    def _out(e):
        """The -o of an entry, relative to its directory (the entry's 'output' is not: CMake gives it from the
        build tree's top)."""
        argv = e['arguments'] if 'arguments' in e else split_command(e['command'])
        return argv[argv.index('-o') + 1] if '-o' in argv else ''

    def load_state(self):
        try:
            st = json.loads(read_text(self.state_file))
            if st.get('version') == STATE_VERSION:
                return st
        except (OSError, ValueError):
            pass
        return {'version': STATE_VERSION, 'files': {}, 'sources': {}}

    def save_state(self):
        tmp = self.state_file + '.tmp'
        with open(tmp, 'w') as fh:
            json.dump(self.state, fh, separators=(',', ':'))
        os.replace(tmp, self.state_file)

    # -- keys and the graph
    def read_version(self, f):
        """The version of a module file s reads. Another library's module (an absolute path) is versioned by its
        content: its install step may copy it unchanged, with a new inode and new time stamps."""
        if os.path.isabs(f):
            sha = file_sha_safe(f, self.state['files'], self.state['files'])
            return sha and 'sha:' + sha
        return mod_token(os.path.join(self.moddir, f))

    def fingerprint(self):
        old_files, files = self.state['files'], {}
        old_src = self.state['sources']
        for s in self.srcs:
            prev = old_src.get(s.rel)
            canon = json.dumps([s.args, s.moddir is not None])
            sha = file_sha(s.file, old_files, files)
            rescan = (prev is None or prev.get('src_sha') != sha or prev.get('canon') != canon
                      or any(file_sha_safe(p, old_files, files) != h for p, h in prev.get('inc', [])))
            if rescan or not s.fortran:
                if s.fortran:
                    s.scan = scan_source(s.file, s.inc_dirs)
                else:
                    s.scan = Scan([], None, [], self.c_includes(s))
            else:
                s.scan = Scan(prev['provides'], tuple(prev['submodule']) if prev['submodule'] else None,
                              prev['uses'], [p for p, _ in prev['inc']])
            inc = [(p, file_sha_safe(p, old_files, files)) for p in s.scan.includes]
            h = hashlib.sha1(canon.encode())
            h.update(sha.encode())
            for p, ih in inc:
                h.update(('%s:%s' % (p, ih)).encode())
            s.key = h.hexdigest()
            s.record = {'src_sha': sha, 'canon': canon, 'inc': inc, 'provides': s.scan.provides,
                        'submodule': list(s.scan.submodule) if s.scan.submodule else None, 'uses': s.scan.uses}
        self.state['files'] = files

    def c_includes(self, s):
        out, todo, seen = [], [s.file], set()
        while todo:
            f = todo.pop()
            for line in read_lines(f):
                m = re.match(r'^\s*#\s*include\s*"([^"]+)"', line)
                if m:
                    p = resolve_include(m.group(1), os.path.dirname(f), s.inc_dirs)
                    if p and p not in seen:
                        seen.add(p)
                        out.append(p)
                        todo.append(p)
        return sorted(out)

    def graph(self):
        provider = {}
        for s in self.srcs:
            for p in s.scan.provides:
                if p in provider:
                    raise SystemExit('simple_lib_build: %s is declared in %s and %s' % (p, provider[p].file, s.file))
                provider[p] = s
        external = {}
        for s in self.srcs:
            deps, reads = set(), []
            for u in s.scan.uses:
                if u in provider:
                    if provider[u] is not s:
                        deps.add(provider[u])
                        reads.append(u + '.mod')
                    continue
                # a module of another library (mlx-fortran, gtk-fortran): its file on the include path, by its
                # absolute path, so that a new version of that library compiles its readers again, as make did
                where = tuple(s.inc_dirs)
                if (u, where) not in external:
                    external[(u, where)] = next((os.path.join(d, u + '.mod') for d in s.inc_dirs
                                                 if d != self.moddir and os.path.isfile(os.path.join(d, u + '.mod'))),
                                                None)
                if external[(u, where)]:
                    reads.append(external[(u, where)])
            if s.scan.submodule:
                anc, parent = s.scan.submodule
                if parent:
                    key = anc + '@' + parent
                    reads.append(key + '.smod')
                else:
                    key = anc
                    reads += [anc + '.mod', anc + '.smod']
                if key in provider:
                    deps.add(provider[key])
            s.deps = sorted(deps, key=lambda d: d.rel)
            s.reads = sorted(set(reads))
            s.users = []
        for s in self.srcs:
            for d in s.deps:
                d.users.append(s)
        order, indeg = [], {s.rel: len(s.deps) for s in self.srcs}
        stack = [s for s in self.srcs if not s.deps]
        while stack:
            s = stack.pop()
            order.append(s)
            for u in s.users:
                indeg[u.rel] -= 1
                if indeg[u.rel] == 0:
                    stack.append(u)
        if len(order) != len(self.srcs):
            loop = sorted(s.file for s in self.srcs if indeg[s.rel] > 0)[:5]
            raise SystemExit('simple_lib_build: the imports form a cycle among %s' % loop)
        self.order = order

    # -- the run
    def run(self):
        os.makedirs(self.a.state, exist_ok=True)
        os.makedirs(self.moddir, exist_ok=True)
        self.fingerprint()
        self.graph()
        old = self.state['sources']
        cur = set(s.rel for s in self.srcs)
        for rel in [r for r in old if r not in cur]:      # a source that left the library takes its files along
            for p in old[rel].get('provides', []):
                for ext in ('.mod', '.smod'):
                    try:
                        os.remove(os.path.join(self.moddir, p + ext))
                    except OSError:
                        pass
            try:
                os.remove(os.path.join(self.a.state, 'obj', rel))
            except OSError:
                pass
            del old[rel]
        # A clean build has no durations: a compile's cost grows with the source's size (an interface's about a
        # fifth of an object's), which is enough to start the long chains and the long compiles first.
        dur = self.state.get('durations', {})
        est = {}
        for s in self.srcs:
            guess = 1.0e-4 * os.path.getsize(s.file)
            est[('ifc', s.rel)] = dur.get('ifc:' + s.rel, 0.2 * guess)
            est[('obj', s.rel)] = dur.get('obj:' + s.rel, guess)
        # longest chain of the build behind each task, on the last build's durations
        bl = {}
        for s in reversed(self.order):
            chain = max((bl[u.rel] for u in s.users), default=0.0)
            head = est[('ifc', s.rel)] if (self.two and s.users) else est[('obj', s.rel)]
            bl[s.rel] = head + chain
        return self.execute(old, est, bl)

    def execute(self, old, est, bl):
        a = self.a
        tmp = os.path.join(a.state, 'tmp')
        shutil.rmtree(tmp, ignore_errors=True)
        os.makedirs(tmp)
        need = {s.rel: len(s.deps) for s in self.srcs}
        ready, running, failed = [], {}, []
        rows, dur = [], dict(self.state.get('durations', {}))
        n_obj = [0]
        settled = set()
        objs_changed = [False]

        def settle(s):
            settled.add(s.rel)
            for u in s.users:
                need[u.rel] -= 1
                if need[u.rel] == 0:
                    evaluate(u)

        def evaluate(s):
            """All the modules s reads are final: decide what of s to compile."""
            prev = old.get(s.rel, {})
            seen = {f: self.read_version(f) for f in s.reads}
            s.seen = seen
            outs = [os.path.join(self.moddir, p + ('.smod' if '@' in p else '.mod')) for p in s.scan.provides]
            outs_missing = not all(os.path.exists(o) for o in outs)
            obj_stale = (prev.get('obj_key') != s.key or prev.get('obj_seen') != seen or not os.path.exists(s.obj))
            if self.two and s.users:
                ifc_stale = prev.get('ifc_key') != s.key or prev.get('ifc_seen') != seen or outs_missing
                if ifc_stale:
                    heapq.heappush(ready, ((0, -bl[s.rel], s.rel), 'ifc', s))
                else:
                    settle(s)
                if obj_stale:
                    heapq.heappush(ready, ((1, -est[('obj', s.rel)], s.rel), 'obj', s))
            else:
                if obj_stale or outs_missing:
                    heapq.heappush(ready, ((1, -bl[s.rel], s.rel), 'obj', s))
                else:
                    settle(s)

        for s in self.srcs:
            if not s.deps:
                evaluate(s)

        def start(kind, s):
            if not s.fortran:
                jdir, launcher = None, self.launch['cxx' if s.file.endswith(('.cpp', '.cc', '.cxx')) else 'c']
            elif kind == 'ifc' or not (self.two and s.users):
                jdir, launcher = self.moddir, self.launch['f']   # writes the module files others read
            else:
                jdir, launcher = os.path.join(tmp, 'j%d' % len(rows) + s.rel.replace(os.sep, '_')), self.launch['f']
                os.makedirs(jdir)
            if kind == 'obj':
                os.makedirs(os.path.dirname(s.obj), exist_ok=True)
                n_obj[0] += 1
                log('Compiling %s' % (os.path.relpath(s.file, a.source_root) if a.source_root else s.file))
            argv = s.command(kind, jdir, launcher)
            errf = os.path.join(tmp, 'err%d' % len(rows) + ('_%s' % kind))
            fh = open(errf, 'w')
            p = subprocess.Popen(argv, cwd=s.cwd, stdout=fh, stderr=subprocess.STDOUT)
            fh.close()
            running[p.pid] = (kind, s, p, time.monotonic(), errf, jdir)
            rows.append(None)

        t0 = time.monotonic()
        try:
            while True:
                while ready and len(running) < self.jobs and not failed:
                    _, kind, s = heapq.heappop(ready)
                    start(kind, s)
                if not running:
                    break
                pid, status = os.waitpid(-1, 0)
                if pid not in running:
                    continue
                kind, s, p, t_start, errf, jdir = running.pop(pid)
                p.returncode = os.WEXITSTATUS(status) if os.WIFEXITED(status) else 1
                t_end = time.monotonic()
                dur['%s:%s' % (kind, s.rel)] = round(t_end - t_start, 3)
                text = read_text(errf)
                os.remove(errf)
                if jdir and jdir.startswith(tmp):
                    shutil.rmtree(jdir, ignore_errors=True)
                rec = old.setdefault(s.rel, {})
                if p.returncode != 0:
                    failed.append((kind, s))
                    # the interface and the object of one source report the same errors: print them once
                    if not any(f[1] is s for f in failed[:-1]):
                        sys.stdout.write(text)
                    continue
                if kind == 'obj' and text:
                    sys.stdout.write(text)     # warnings: the interface compile reports the same, so only here
                if kind == 'ifc':
                    rec['ifc_key'], rec['ifc_seen'] = s.key, s.seen
                    settle(s)
                else:
                    rec['obj_key'], rec['obj_seen'] = s.key, s.seen
                    objs_changed[0] = True
                    if not (self.two and s.users):
                        settle(s)
        except KeyboardInterrupt:
            for kind, s, p, _, _, _ in running.values():
                p.kill()
            failed.append(('interrupted', None))
        finally:
            for s in self.srcs:
                rec = old.setdefault(s.rel, {})
                rec.update(s.record)
            self.state['durations'] = dur
            self.save_state()
        wall = time.monotonic() - t0
        if failed:
            log('simple_lib_build: %d compile(s) failed; the archive was not updated' % len([f for f in failed if f[1]]))
            return 1
        if len(settled) != len(self.srcs):
            log('simple_lib_build: %d sources could not be scheduled' % (len(self.srcs) - len(settled)))
            return 1
        archive = os.path.normpath(a.archive)
        listed = os.path.join(a.state, 'archive_members.txt')
        members = '\n'.join(s.rel for s in self.srcs)
        same_members = os.path.exists(listed) and read_text(listed) == members
        if objs_changed[0] or not os.path.exists(archive) or not same_members:
            new = os.path.join(tmp, 'lib.a')
            objroot = os.path.join(a.state, 'obj')
            subprocess.check_call([a.ar, 'qc', new] + [s.rel for s in self.srcs], cwd=objroot)
            if a.ranlib:
                subprocess.check_call([a.ranlib, new])
            os.makedirs(os.path.dirname(archive), exist_ok=True)
            os.replace(new, archive)
            with open(listed, 'w') as fh:
                fh.write(members)
            log('simple_lib_build: %d of %d sources compiled in %.1f s (%s, %d jobs); %s written'
                % (n_obj[0], len(self.srcs), wall, 'interfaces first' if self.two else 'one pass', self.jobs,
                   os.path.basename(archive)))
        shutil.rmtree(tmp, ignore_errors=True)
        return 0


def file_sha_safe(path, stats, new_stats):
    try:
        return file_sha(path, stats, new_stats)
    except OSError:
        return None


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    ap.add_argument('--build', required=True, help='the CMake build tree (its compile_commands.json)')
    ap.add_argument('--objects', required=True, help="the object directory of the library's source target")
    ap.add_argument('--archive', required=True, help='the static library to write')
    ap.add_argument('--state', required=True, help="this script's directory: objects, state, temporary files")
    ap.add_argument('--ar', required=True)
    ap.add_argument('--ranlib', default='')
    ap.add_argument('--source-root', default='', help='printed paths are relative to it')
    ap.add_argument('--jobs', type=int, default=0, help='default: SIMPLE_BUILD_JOBS, make -j, physical cores')
    ap.add_argument('--mode', choices=('auto', 'one', 'two'), default='auto')
    ap.add_argument('--launcher-fortran', default='')
    ap.add_argument('--launcher-c', default='')
    ap.add_argument('--launcher-cxx', default='')
    a = ap.parse_args(argv)
    return Build(a).run()


if __name__ == '__main__':
    sys.exit(main())

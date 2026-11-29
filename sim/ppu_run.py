#!/usr/bin/env python3
"""ppu_run.py - run the PPU scenes in the RTL (Icarus Verilog) and in the reference model: the
scenes of tests/ppu/, and the scenes that sim/ppu_bgscenes.py, sim/ppu_objscenes.py,
sim/ppu_winscenes.py, sim/ppu_mosscenes.py, sim/ppu_m7scenes.py, and sim/ppu_p10scenes.py make in build/ppu/gen/.

For each scene: the RTL dump must equal the model dump, and each line of the model dump must have
the CRC32 of tests/ppu/<name>.expect. The pictures are in build/ppu/<name>.png.
Option --update writes the .expect files from the model: check the difference before you keep it.
Option --shard <k>/<n> runs only each n-th scene, from the k-th: the n parts are the full list."""
import os, subprocess, sys, zlib
from concurrent.futures import ProcessPoolExecutor
import ppu_bgscenes, ppu_cmp, ppu_m7scenes, ppu_mosscenes, ppu_p10scenes, ppu_objscenes, ppu_ref, ppu_scenes, ppu_winscenes
import run_tests

ROOT = ppu_scenes.ROOT
BUILD = os.path.join(ROOT, 'build', 'ppu')
# the first scene also runs with these patterns of mce (0 each clk, 1 each second clk, 2 random)
MCE_PATTERNS = (1, 2)


_files = []


def scene_files():
    """The scenes of the repository, then the generated ones (made once in each run of Python)."""
    if not _files:
        _files.extend(_scene_files())
    return _files


def _scene_files():
    committed = sorted(os.path.join(ppu_scenes.DIR, f) for f in os.listdir(ppu_scenes.DIR) if f.endswith('.scn'))
    gen = os.path.join(BUILD, 'gen')
    return (committed + ppu_bgscenes.generate(gen, ROOT) + ppu_objscenes.generate(gen, ROOT)
            + ppu_winscenes.generate(gen, ROOT) + ppu_mosscenes.generate(gen, ROOT)
            + ppu_m7scenes.generate(gen, ROOT)
            + ppu_p10scenes.generate(gen, ROOT))


def compile_bench(sources, work):
    vvp = os.path.join(work, 'tb_ppu.vvp')
    subprocess.run([os.environ.get('IVERILOG', 'iverilog'), '-g2012', '-s', 'tb_ppu', '-o', vvp]
                   + sources + [os.path.join(ROOT, 'tb', 'tb_ppu.v')], check=True)
    return vvp


def run_rtl(vvp, scene, work, mce):
    name = scene['name']
    cmd = os.path.join(work, name + '.cmd')
    with open(cmd, 'w') as f:
        for w in scene['writes']:
            f.write("%d %d %x %x\n" % w)
    out = os.path.join(work, name + '.out')
    if os.path.exists(out):
        os.remove(out)
    args = [os.environ.get('VVP', 'vvp'), '-n', vvp, '+cmd=' + cmd, '+out=' + out, '+mce=%d' % mce,
            '+pal=%d' % (scene['region'] == 'pal'), '+frames=%d' % scene['frames'],
            '+compare=%d' % scene['compare']]
    if 'cgram' in scene['loads']:
        args.append('+cgram=' + os.path.join(ROOT, scene['loads']['cgram']))
    if 'vram' in scene['loads']:
        words = ppu_scenes.read_vram(os.path.join(ROOT, scene['loads']['vram']))
        for half, shift in (('l', 0), ('h', 8)):
            path = os.path.join(work, '%s.vram%s' % (name, half))
            with open(path, 'w') as f:
                f.write(''.join('@%x %02x\n' % (a, (w >> shift) & 255) for a, w in words))
            args.append('+vram%s=%s' % (half, path))
    if 'oam' in scene['loads']:
        values = open(os.path.join(ROOT, scene['loads']['oam'])).read().split()
        values += ['00'] * (544 - len(values))
        low = ['%s%s' % (values[i + 1], values[i]) for i in range(0, 512, 2)]
        for half, lines in (('l', low), ('h', values[512:544])):
            path = os.path.join(work, '%s.oam%s' % (name, half))
            with open(path, 'w') as f:
                f.write('\n'.join(lines) + '\n')
            args.append('+oam%s=%s' % (half, path))
    flags = os.path.join(work, name + '.flags')
    if os.path.exists(flags):
        os.remove(flags)
    args.append('+flags=' + flags)
    done = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=600)
    if done.returncode != 0 or not os.path.exists(out) or not os.path.exists(flags):
        return None, None, done.stdout.strip()
    return ppu_cmp.read_dump(out), open(flags).read().splitlines(), ''


def expect_path(scene_path):
    return os.path.join(ppu_scenes.DIR, os.path.basename(scene_path)[:-len('.scn')] + '.expect')


def crcs(lines):
    return ['%08x' % zlib.crc32(line.encode()) for line in lines]


def one_scene(job):
    """Model and RTL for one scene: (name, number of lines, patterns, problems)."""
    path, vvp, work, update, patterns = job
    scene = ppu_scenes.parse(path)
    name = scene['name']
    model_flags = []
    model = ppu_ref.render(scene, flags=model_flags)
    if update:
        with open(expect_path(path), 'w', newline='\n') as f:
            f.write('\n'.join(crcs(model)) + '\n')
    problems = []
    try:
        expect = open(expect_path(path)).read().split()
    except OSError:
        expect = []
    if crcs(model) != expect:
        problems.append("the model does not give the CRC list of %s" % os.path.basename(expect_path(path)))
    model_dump = [line.split() for line in model]
    wrong = os.path.join(work, name + '.rtl.png')
    if os.path.exists(wrong):
        os.remove(wrong)                       # from an earlier run
    for mce in patterns:
        rtl, rtl_flags, error = run_rtl(vvp, scene, work, mce)
        if rtl is None:
            problems.append("mce %d: the simulation failed: %s" % (mce, error))
            continue
        if rtl_flags != model_flags:
            first = next((i for i, (a, b) in enumerate(zip(rtl_flags, model_flags)) if a != b),
                         min(len(rtl_flags), len(model_flags)))
            problems.append("mce %d: sprite flags: RTL %s, model %s" % (mce, rtl_flags[first:first + 2],
                                                                         model_flags[first:first + 2]))
        diff = ppu_cmp.difference(rtl, model_dump)
        if diff:
            problems.append("mce %d: RTL against model: %s" % (mce, diff))
            ppu_cmp.picture(rtl, wrong)
    ppu_cmp.picture(model_dump, os.path.join(work, name + '.png'))
    return name, len(model), len(patterns), problems


def scene_jobs(sources, work, update=False, all_patterns=True, scenes=None):
    """Compile the bench in `work`. Return one argument of one_scene for each scene."""
    os.makedirs(work, exist_ok=True)
    sources = sources or [os.path.join(ROOT, p) for p in run_tests.RTL]
    vvp = compile_bench(sources, work)
    # the first scene of the list, and one with backgrounds, also run with the other mce patterns
    jobs = []
    for path in scenes or scene_files():
        extra = all_patterns and os.path.basename(path) in ('backdrop_bright.scn', 'm1_midline.scn')
        jobs.append((path, vvp, work, update, (0,) + (MCE_PATTERNS if extra else ())))
    return jobs


def run(update=False, shard=(1, 1)):
    """The scenes of the part shard (all of them without parts), run_tests.jobs() at a time. Return
    the number of failing scenes."""
    part, parts = shard
    jobs = scene_jobs(None, BUILD, update)
    if parts > 1:
        total = len(jobs)
        jobs = jobs[part - 1::parts]
        print("PPU scenes, part %d of %d: %d of %d scenes" % (part, parts, len(jobs), total), flush=True)
    fails = 0
    with ProcessPoolExecutor(max_workers=run_tests.jobs()) as pool:
        for name, lines, patterns, problems in pool.map(one_scene, jobs):
            fails += bool(problems)
            print("%-4s %s (%d lines, %d mce pattern%s)" % ('FAIL' if problems else 'ok', name, lines,
                                                           patterns, 's' if patterns > 1 else ''))
            for p in problems:
                print("     " + p)
    return fails


if __name__ == '__main__':
    args = sys.argv[1:]
    shard = (1, 1)
    if '--shard' in args:
        at = args.index('--shard')
        shard = run_tests.shard_of(''.join(args[at + 1:at + 2]))
        del args[at:at + 2]
    if args not in ([], ['--update']):        # do not run another list than the one asked for
        raise SystemExit("unknown options: " + " ".join(args))
    fails = run(update=bool(args), shard=shard)
    print("PPU scenes: %s" % ('PASS' if not fails else '%d FAILED' % fails))
    sys.exit(1 if fails else 0)

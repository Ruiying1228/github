"""Run the installed imagegen CLI unchanged, with automatic retries disabled."""
import importlib.util
import os
from pathlib import Path
import sys
import json


def main():
    args = sys.argv[1:]
    if '--job' not in args:
        raise SystemExit('Provide --job for the user-approved plan.')
    index = args.index('--job')
    job = Path(args[index + 1]).resolve()
    del args[index:index + 2]
    from ad_video import plan, approved, read, save, locked
    approved(job, plan(job), read(job / 'state.json'), frames=False)
    if not args or args[0] not in ('edit', 'generate'):
        raise SystemExit('Use edit or generate; batch retries are intentionally unavailable.')
    if '--model' in args or any(x.startswith('--model=') for x in args):
        raise SystemExit('Model is fixed to the user-configured gpt-image-2.')
    if '--force' in args or '--n' in args or any(x.startswith('--n=') for x in args):
        raise SystemExit('One image per invocation; do not overwrite existing outputs.')
    args += ['--model', 'gpt-image-2', '--n', '1']
    if '--out' not in args or '--out-dir' in args:
        raise SystemExit('Use an explicit --out file; output directories are unsupported.')
    out_path = Path(args[args.index('--out') + 1]).resolve()
    if '--downscale-max-dim' in args or '--output-format' in args:
        raise SystemExit('Use a single PNG output, no derived outputs.')
    if out_path.suffix.lower() != '.png':
        raise SystemExit('Reference output must be PNG.')
    if out_path.exists() or Path(str(out_path)+'.response.json').exists():
        raise SystemExit('Output or recoverable response already exists; no API call made.')
    marker = Path(str(out_path)+'.submission.json')
    if marker.exists() and '--dry-run' not in args:
        raise SystemExit('Prior image submission recorded. Recover it before any new paid call.')
    if args[0] == 'edit':
        for i, arg in enumerate(args):
            if arg == '--image' and Path(args[i + 1]).stat().st_size >= 20 * 1024**2:
                raise SystemExit('Reference image exceeds platform 20 MiB limit.')
    import openai
    original = openai.OpenAI

    class NoRetryClient(original):
        def __init__(self, *a, **kw):
            kw.update(max_retries=0, timeout=600.0)
            super().__init__(*a, **kw)
            for method in ('generate', 'edit'):
                actual = getattr(self.images, method)

                def guarded(*a, _actual=actual, **kw):
                    result = _actual(*a, **kw)
                    if any(not x.b64_json for x in (result.data or [])):
                        out = args[args.index('--out') + 1] if '--out' in args else 'output.png'
                        p = Path(out + '.response.json')
                        p.parent.mkdir(parents=True, exist_ok=True)
                        fd = os.open(p, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
                        with os.fdopen(fd, 'w') as f:
                            json.dump(result.model_dump(), f)
                        raise RuntimeError('Image response requires URL recovery; saved privately beside output. Do not regenerate.')
                    return result
                setattr(self.images, method, guarded)

    openai.OpenAI = NoRetryClient
    cli = Path.home() / '.codex/skills/.system/imagegen/scripts/image_gen.py'
    spec = importlib.util.spec_from_file_location('installed_imagegen_cli', cli)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    sys.argv = [str(cli)] + args
    try:
        with locked(job):
            if '--dry-run' not in args:
                if marker.exists() or out_path.exists():
                    raise ValueError('Image output or submission already exists.')
                save(marker, {'status':'submission_unknown'})
            result = module.main()
            if '--dry-run' not in args:
                save(marker, {'status':'completed','output_exists':out_path.exists()})
            return result
    except Exception as exc:
        # SDK exceptions can contain response bodies and signed URLs.
        print(f'Image call stopped ({type(exc).__name__}); do not automatically repeat POST.', file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())

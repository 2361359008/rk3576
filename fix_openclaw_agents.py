from pathlib import Path

agents = Path('/home/user/.openclaw/workspace/AGENTS.md')
rule = Path('/tmp/openclaw_factory_rule.txt').read_text()
text = agents.read_text(errors='replace')
marker = '## Factory Reset Persistence Rule'
if marker in text:
    text = text[:text.index(marker)].rstrip() + '\n\n' + rule
else:
    text = text.rstrip() + '\n\n' + rule
agents.write_text(text)

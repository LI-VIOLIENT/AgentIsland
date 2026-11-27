import path from 'node:path';

export const TextSanitizer = {
  stripMarkdown(raw: string): string {
    let text = raw.replace(/\[([^\]]+)\]\([^\)]+\)/g, '$1');
    text = text
      .replace(/\*\*/g, '')
      .replace(/__/g, '')
      .replace(/`/g, '')
      .replace(/\|/g, ' ');

    const lines = text.split(/\r?\n/).map((line) => {
      let trimmed = line.trim();
      while (trimmed.startsWith('#')) {
        trimmed = trimmed.slice(1).trim();
      }
      if (trimmed.startsWith('- ') || trimmed.startsWith('* ')) {
        trimmed = trimmed.slice(2).trim();
      }
      return trimmed;
    });

    return this.collapseWhitespace(lines.filter((l) => l.length > 0).join(' '));
  },

  collapseWhitespace(raw: string): string {
    return raw.trim().split(/\s+/).filter(Boolean).join(' ');
  },

  truncate(raw: string, maxLength: number): string {
    const collapsed = this.collapseWhitespace(raw);
    if (collapsed.length <= maxLength) {
      return collapsed;
    }
    return collapsed.slice(0, Math.max(0, maxLength - 1)) + '…';
  },

  isRawUUIDOrRandomFolder(text: string): boolean {
    const trimmed = text.trim();
    if (/^[0-9a-fA-F]{8}-[0-9a-fA-F-]{8,}$/.test(trimmed)) {
      return true;
    }
    if (/^[0-9a-fA-F]{24,}$/.test(trimmed)) {
      return true;
    }
    return false;
  },

  isNoiseTitle(raw: string): boolean {
    const trimmed = raw.trim();
    if (!trimmed) return true;
    const lower = trimmed.toLowerCase();

    const noisePrefixes = [
      '<environment_context>',
      '<app-context>',
      '<local-command',
      '<command-name>',
      '<system_message>',
      'current time when this message',
      '[消息来源]',
      '[request interrupted',
    ];
    if (noisePrefixes.some((p) => lower.startsWith(p))) {
      return true;
    }
    if (
      lower === 'new maker' ||
      lower === 'untitled' ||
      lower === 'codex' ||
      lower === 'claude' ||
      lower === 'claude code'
    ) {
      return true;
    }
    if (this.isRawUUIDOrRandomFolder(trimmed)) {
      return true;
    }
    if (lower.startsWith('new-chat-')) {
      return true;
    }
    return false;
  },

  cleanAgyToolOutput(raw: string): string {
    const lines = raw
      .split(/\r?\n/)
      .map((l) => l.trim())
      .filter((line) => {
        if (!line) return false;
        if (line.startsWith('Created At:') || line.startsWith('Completed At:')) return false;
        return true;
      });

    if (lines.length === 0) return '工具执行完成';
    const first = lines[0];

    if (first.startsWith('Tool is running as a background task')) {
      return '后台命令运行中';
    }
    if (first === 'Command exited with code 0') {
      const outIdx = lines.indexOf('Command output:');
      if (outIdx >= 0 && outIdx + 1 < lines.length) {
        const preview = lines.slice(outIdx + 1, outIdx + 3).join(' ');
        if (preview) {
          return this.truncate(`命令成功: ${preview}`, 96);
        }
      }
      return '命令执行成功';
    }
    if (first.startsWith('Command exited with code ')) {
      return this.truncate(first.replace('Command exited with code ', '命令退出码 '), 96);
    }
    if (first.startsWith('Made ') && first.includes(' replacement')) {
      const fileName = extractBasename(first);
      return fileName ? `已修改 ${fileName}` : this.truncate(first, 96);
    }
    if (first === 'Created file.' || first.startsWith('Created file')) {
      return '已创建文件';
    }
    if (first.startsWith('Showing lines ')) {
      return '已读取文件内容';
    }
    if (first.startsWith('Task:') || first.startsWith('Status:')) {
      return '后台任务状态更新';
    }
    return this.truncate(this.stripMarkdown(lines.slice(0, 2).join(' ')), 96);
  },

  friendlyToolName(rawName: string): string {
    switch (rawName) {
      case 'run_command':
      case 'Bash':
        return '执行命令';
      case 'read_file':
      case 'Read':
      case 'view_file':
        return '读取文件';
      case 'edit_file':
      case 'Edit':
      case 'replace_file_content':
      case 'multi_replace_file_content':
        return '编辑文件';
      case 'write_file':
      case 'Write':
      case 'write_to_file':
        return '写入文件';
      case 'Grep':
      case 'grep_search':
        return '代码搜索';
      case 'Glob':
      case 'find_by_name':
        return '查找文件';
      case 'search_web':
        return '联网搜索';
      case 'invoke_subagent':
      case 'Agent':
        return '调用子代理';
      case 'command_status':
        return '检查命令状态';
      default:
        return rawName;
    }
  },
};

function extractBasename(line: string): string | null {
  const match = line.match(/(?:[a-zA-Z]:\\|\/)[^\s:]+/);
  if (!match) return null;
  const p = match[0].replace(/\\/g, '/');
  const base = path.posix.basename(p);
  return base || null;
}

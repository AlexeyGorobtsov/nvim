local finder = require("local-plugins.simple-finder")

-- Команды
vim.api.nvim_create_user_command("FindFiles", finder.find_files, {})
vim.api.nvim_create_user_command("FindDirs", finder.find_directories, {})
vim.api.nvim_create_user_command("FindBuffers", finder.find_buffers, {})
vim.api.nvim_create_user_command("FindRecent", finder.recent_files, {})
vim.api.nvim_create_user_command("FindGit", finder.git_files, {})
vim.api.nvim_create_user_command("FindGrep", finder.live_grep, {})
vim.api.nvim_create_user_command("FindCheck", finder.check, {})
vim.api.nvim_create_user_command("FindHelp", finder.show_help, {})

local map = vim.keymap.set
map("n", "<C-p>", finder.find_files, { desc = "Find Files" })
map("n", "<leader>fp", finder.find_path, { desc = "Find Path" })
map("n", "<leader>ff", finder.find_files, { desc = "Find Files" })
map("n", "<leader>fd", finder.find_directories, { desc = "Find Dirs" })
map("n", "<leader>fb", finder.find_buffers, { desc = "Buffers" })
map("n", "<leader>fg", finder.live_grep, { desc = "Grep (QF)" })
map("n", "<leader>fG", finder.git_files, { desc = "Git Files" })
map("n", "<leader>fr", finder.recent_files, { desc = "Recent" })
map("n", "<leader>f?", finder.show_help, { desc = "Finder Help" })

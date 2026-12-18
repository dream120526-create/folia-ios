// CZlib 模块桥：仅暴露系统 zlib.h 给 Swift（import CZlib）。
// 本编译单元保证静态库产物 libCZlib.a 生成（纯头文件 target 不会产出 .a，
// 导致依赖方链接报 library 'CZlib' not found）。真实解压逻辑在 Swift 侧
// 直接调用 zlib C API（inflateInit2_ 等），此处无业务代码。
#include <zlib.h>

const int folia_czlib_shim_version = 1;
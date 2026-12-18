// 镜台 Diorama 点精灵着色器（对齐上游 three.js 粒子材质；参数由 Swift 模型传入）
#include <metal_stdlib>
using namespace metal;

struct DioramaUniforms {
    float4x4 mvp;
};

struct DioramaVertexIn {
    float3 position [[attribute(0)]];
    float3 color    [[attribute(1)]];
    float  size     [[attribute(2)]];
    float  alpha    [[attribute(3)]];
};

struct DioramaVertexOut {
    float4 position [[position]];
    float3 color;
    float  size     [[point_size]];
    float  alpha;
};

vertex DioramaVertexOut dioramaVertex(
    const DioramaVertexIn in [[stage_in]],
    constant DioramaUniforms &uniforms [[buffer(1)]]) {
    DioramaVertexOut out;
    out.position = uniforms.mvp * float4(in.position, 1.0);
    out.color = in.color;
    out.size = in.size;
    out.alpha = in.alpha;
    return out;
}

fragment float4 dioramaFragment(DioramaVertexOut in [[stage_in]]) {
    // 软圆点：距精灵中心越近越实，边缘羽化（上游粒子辉光材质的等价 2D 衰减）。
    float2 coord = in.position.xy / in.size - 0.5;
    float dist = length(coord * 2.0);
    float edge = smoothstep(1.0, 0.2, dist);
    float alpha = in.alpha * edge;
    if (alpha < 0.003) { discard_fragment(); }
    return float4(in.color, alpha);
}

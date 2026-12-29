#include "gpu.h"

Gpu::Gpu()
    : m_source(openNvidiaGpu())
{
    if (!m_source)
        m_source = openAmdGpu();
    if (m_source)
        m_info = m_source->info();
}

GpuSample Gpu::sample(bool withProcs)
{
    return m_source ? m_source->sample(withProcs) : GpuSample();
}

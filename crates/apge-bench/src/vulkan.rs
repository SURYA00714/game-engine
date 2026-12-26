//! Isolated headless Vulkan baseline renderer using `ash` (Phase 2).
//!
//! This is the ONLY module in the workspace permitted to use `unsafe`.
//! Every `unsafe` block documents its Vulkan safety invariant.

#![allow(unsafe_code)]

use std::ffi::{CStr, CString, c_void};
use std::fs::File;
use std::io::{BufWriter, Write};
use std::mem::{size_of, size_of_val};
use std::path::Path;
use std::ptr;
use std::slice;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Instant;

use ash::ext::debug_utils;
use ash::vk;

use crate::cave::{CaveMesh, Vertex, look_at, mat4_mul, perspective_vulkan};

const VERT_SPV: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/cave.vert.spv"));
const FRAG_SPV: &[u8] = include_bytes!(concat!(env!("OUT_DIR"), "/cave.frag.spv"));
const VALIDATION_LAYER: &CStr = c"VK_LAYER_KHRONOS_validation";

static VALIDATION_ERRORS: AtomicU64 = AtomicU64::new(0);
static VALIDATION_WARNINGS: AtomicU64 = AtomicU64::new(0);

/// Measured results returned from a headless cave baseline render run.
#[derive(Debug, Clone)]
pub struct RenderReport {
    /// Physical device name reported by Vulkan.
    pub device_name: String,
    /// Number of rendered frames.
    pub frames: u64,
    /// Average CPU wall-clock time per frame (ms).
    pub cpu_ms_avg: f64,
    /// Average GPU timestamp duration per frame (ms), or `0.0` if unsupported.
    pub gpu_ms_avg: f64,
    /// Vertex count uploaded for the cave mesh.
    pub vertices: u64,
    /// Triangle count rendered per frame.
    pub triangles: u64,
    /// Number of Khronos validation errors seen during the run.
    pub validation_errors: u64,
    /// Number of Khronos validation warnings seen during the run.
    pub validation_warnings: u64,
}

unsafe extern "system" fn vulkan_debug_callback(
    message_severity: vk::DebugUtilsMessageSeverityFlagsEXT,
    _message_type: vk::DebugUtilsMessageTypeFlagsEXT,
    p_callback_data: *const vk::DebugUtilsMessengerCallbackDataEXT<'_>,
    _p_user_data: *mut c_void,
) -> vk::Bool32 {
    if message_severity.contains(vk::DebugUtilsMessageSeverityFlagsEXT::ERROR) {
        VALIDATION_ERRORS.fetch_add(1, Ordering::Relaxed);
    } else if message_severity.contains(vk::DebugUtilsMessageSeverityFlagsEXT::WARNING) {
        VALIDATION_WARNINGS.fetch_add(1, Ordering::Relaxed);
    }
    if !p_callback_data.is_null() {
        // SAFETY: Vulkan guarantees `p_callback_data` is valid for the duration of the callback.
        let data = unsafe { &*p_callback_data };
        if !data.p_message.is_null() {
            // SAFETY: Vulkan guarantees `p_message` is a valid NUL-terminated UTF-8/ASCII string.
            let msg = unsafe { CStr::from_ptr(data.p_message) }.to_string_lossy();
            eprintln!("[vk-validation] {msg}");
        }
    }
    vk::FALSE
}

struct AllocatedBuffer {
    buffer: vk::Buffer,
    memory: vk::DeviceMemory,
}

struct AllocatedImage {
    image: vk::Image,
    memory: vk::DeviceMemory,
    view: vk::ImageView,
}

struct VulkanContext {
    _entry: ash::Entry,
    instance: ash::Instance,
    debug_loader: Option<debug_utils::Instance>,
    debug_messenger: Option<vk::DebugUtilsMessengerEXT>,
    physical_device: vk::PhysicalDevice,
    device_name: String,
    timestamp_period_ns: f64,
    device: ash::Device,
    queue: vk::Queue,
    command_pool: vk::CommandPool,
    command_buffer: vk::CommandBuffer,
    fence: vk::Fence,
    query_pool: Option<vk::QueryPool>,
    render_pass: vk::RenderPass,
    pipeline_layout: vk::PipelineLayout,
    pipeline: vk::Pipeline,
    color_img: AllocatedImage,
    depth_img: AllocatedImage,
    framebuffer: vk::Framebuffer,
    vertex_buf: AllocatedBuffer,
    index_buf: AllocatedBuffer,
    readback_buf: AllocatedBuffer,
    index_count: u32,
}

impl Drop for VulkanContext {
    fn drop(&mut self) {
        // SAFETY: All handles belong to `self.device` and are idle after `device_wait_idle`.
        unsafe {
            let _ = self.device.device_wait_idle();
            self.device.destroy_buffer(self.readback_buf.buffer, None);
            self.device.free_memory(self.readback_buf.memory, None);
            self.device.destroy_buffer(self.index_buf.buffer, None);
            self.device.free_memory(self.index_buf.memory, None);
            self.device.destroy_buffer(self.vertex_buf.buffer, None);
            self.device.free_memory(self.vertex_buf.memory, None);
            self.device.destroy_framebuffer(self.framebuffer, None);
            self.device.destroy_image_view(self.color_img.view, None);
            self.device.destroy_image(self.color_img.image, None);
            self.device.free_memory(self.color_img.memory, None);
            self.device.destroy_image_view(self.depth_img.view, None);
            self.device.destroy_image(self.depth_img.image, None);
            self.device.free_memory(self.depth_img.memory, None);
            self.device.destroy_pipeline(self.pipeline, None);
            self.device
                .destroy_pipeline_layout(self.pipeline_layout, None);
            self.device.destroy_render_pass(self.render_pass, None);
            if let Some(qp) = self.query_pool {
                self.device.destroy_query_pool(qp, None);
            }
            self.device.destroy_fence(self.fence, None);
            self.device.destroy_command_pool(self.command_pool, None);
            self.device.destroy_device(None);
            if let (Some(loader), Some(messenger)) = (&self.debug_loader, self.debug_messenger) {
                loader.destroy_debug_utils_messenger(messenger, None);
            }
            self.instance.destroy_instance(None);
        }
    }
}

fn find_memory_type(
    mem_props: &vk::PhysicalDeviceMemoryProperties,
    type_filter: u32,
    required: vk::MemoryPropertyFlags,
) -> Result<u32, String> {
    for i in 0..mem_props.memory_type_count {
        let supported = (type_filter & (1 << i)) != 0;
        let has_flags = mem_props.memory_types[i as usize]
            .property_flags
            .contains(required);
        if supported && has_flags {
            return Ok(i);
        }
    }
    Err(format!(
        "no matching Vulkan memory type for flags {required:?}"
    ))
}

fn create_shader_module(device: &ash::Device, bytes: &[u8]) -> Result<vk::ShaderModule, String> {
    if !bytes.len().is_multiple_of(4) || bytes.is_empty() {
        return Err(String::from(
            "SPIR-V bytecode length must be non-empty multiple of 4",
        ));
    }
    let words: Vec<u32> = bytes
        .as_chunks::<4>()
        .0
        .iter()
        .map(|c| u32::from_le_bytes(*c))
        .collect();
    let info = vk::ShaderModuleCreateInfo::default().code(&words);
    // SAFETY: `words` is properly aligned u32 SPIR-V validated by `glslangValidator`.
    unsafe { device.create_shader_module(&info, None) }
        .map_err(|e| format!("create_shader_module failed: {e}"))
}

fn create_buffer_with_data(
    instance: &ash::Instance,
    physical_device: vk::PhysicalDevice,
    device: &ash::Device,
    usage: vk::BufferUsageFlags,
    properties: vk::MemoryPropertyFlags,
    size: vk::DeviceSize,
    initial_data: Option<&[u8]>,
) -> Result<AllocatedBuffer, String> {
    let info = vk::BufferCreateInfo::default()
        .size(size)
        .usage(usage)
        .sharing_mode(vk::SharingMode::EXCLUSIVE);
    // SAFETY: `info` specifies a valid non-zero buffer size and usage.
    let buffer =
        unsafe { device.create_buffer(&info, None) }.map_err(|e| format!("create_buffer: {e}"))?;
    // SAFETY: `buffer` was just created on `device`.
    let reqs = unsafe { device.get_buffer_memory_requirements(buffer) };
    // SAFETY: `physical_device` belongs to `instance`.
    let mem_props = unsafe { instance.get_physical_device_memory_properties(physical_device) };
    let mem_type = match find_memory_type(&mem_props, reqs.memory_type_bits, properties) {
        Ok(idx) => idx,
        Err(e) => {
            // SAFETY: Clean up `buffer` before returning error.
            unsafe { device.destroy_buffer(buffer, None) };
            return Err(e);
        }
    };
    let alloc_info = vk::MemoryAllocateInfo::default()
        .allocation_size(reqs.size)
        .memory_type_index(mem_type);
    // SAFETY: `alloc_info` matches device requirements and chosen memory type.
    let memory = match unsafe { device.allocate_memory(&alloc_info, None) } {
        Ok(m) => m,
        Err(e) => {
            // SAFETY: Clean up `buffer` on allocation failure.
            unsafe { device.destroy_buffer(buffer, None) };
            return Err(format!("allocate_memory: {e}"));
        }
    };
    // SAFETY: `memory` is freshly allocated and meets `buffer` alignment/size.
    if let Err(e) = unsafe { device.bind_buffer_memory(buffer, memory, 0) } {
        // SAFETY: Clean up both handles on bind failure.
        unsafe {
            device.destroy_buffer(buffer, None);
            device.free_memory(memory, None);
        }
        return Err(format!("bind_buffer_memory: {e}"));
    }

    if let Some(bytes) = initial_data {
        if (bytes.len() as u64) > size {
            // SAFETY: Clean up before returning error.
            unsafe {
                device.destroy_buffer(buffer, None);
                device.free_memory(memory, None);
            }
            return Err(String::from("initial buffer data exceeds allocated size"));
        }
        // SAFETY: Host-visible coherent memory mapped strictly within `bytes.len()`.
        unsafe {
            let mapped = device
                .map_memory(memory, 0, bytes.len() as u64, vk::MemoryMapFlags::empty())
                .map_err(|e| format!("map_memory: {e}"))?;
            ptr::copy_nonoverlapping(bytes.as_ptr(), mapped.cast::<u8>(), bytes.len());
            device.unmap_memory(memory);
        }
    }

    Ok(AllocatedBuffer { buffer, memory })
}

struct ImageSpec {
    width: u32,
    height: u32,
    format: vk::Format,
    usage: vk::ImageUsageFlags,
    aspect: vk::ImageAspectFlags,
}

fn create_image_2d(
    instance: &ash::Instance,
    physical_device: vk::PhysicalDevice,
    device: &ash::Device,
    spec: ImageSpec,
) -> Result<AllocatedImage, String> {
    let info = vk::ImageCreateInfo::default()
        .image_type(vk::ImageType::TYPE_2D)
        .format(spec.format)
        .extent(vk::Extent3D {
            width: spec.width,
            height: spec.height,
            depth: 1,
        })
        .mip_levels(1)
        .array_layers(1)
        .samples(vk::SampleCountFlags::TYPE_1)
        .tiling(vk::ImageTiling::OPTIMAL)
        .usage(spec.usage)
        .sharing_mode(vk::SharingMode::EXCLUSIVE)
        .initial_layout(vk::ImageLayout::UNDEFINED);

    // SAFETY: `info` defines a valid 2D image extent and format.
    let image =
        unsafe { device.create_image(&info, None) }.map_err(|e| format!("create_image: {e}"))?;
    // SAFETY: `image` was just created on `device`.
    let reqs = unsafe { device.get_image_memory_requirements(image) };
    // SAFETY: `physical_device` belongs to `instance`.
    let mem_props = unsafe { instance.get_physical_device_memory_properties(physical_device) };
    let mem_type = find_memory_type(
        &mem_props,
        reqs.memory_type_bits,
        vk::MemoryPropertyFlags::DEVICE_LOCAL,
    )?;
    let alloc_info = vk::MemoryAllocateInfo::default()
        .allocation_size(reqs.size)
        .memory_type_index(mem_type);
    // SAFETY: Allocation size and type satisfy `image` requirements.
    let memory = unsafe { device.allocate_memory(&alloc_info, None) }
        .map_err(|e| format!("allocate image memory: {e}"))?;
    // SAFETY: Fresh memory bound at offset 0.
    unsafe { device.bind_image_memory(image, memory, 0) }
        .map_err(|e| format!("bind_image_memory: {e}"))?;

    let view_info = vk::ImageViewCreateInfo::default()
        .image(image)
        .view_type(vk::ImageViewType::TYPE_2D)
        .format(spec.format)
        .subresource_range(vk::ImageSubresourceRange {
            aspect_mask: spec.aspect,
            base_mip_level: 0,
            level_count: 1,
            base_array_layer: 0,
            layer_count: 1,
        });
    // SAFETY: `image` has bound memory and matching format/aspect.
    let view = unsafe { device.create_image_view(&view_info, None) }
        .map_err(|e| format!("create_image_view: {e}"))?;

    Ok(AllocatedImage {
        image,
        memory,
        view,
    })
}

fn select_physical_device(
    instance: &ash::Instance,
) -> Result<(vk::PhysicalDevice, u32, String, f64, bool), String> {
    // SAFETY: `instance` is valid.
    let devices = unsafe { instance.enumerate_physical_devices() }
        .map_err(|e| format!("enumerate_physical_devices: {e}"))?;
    if devices.is_empty() {
        return Err(String::from("no Vulkan physical devices found"));
    }

    let mut best: Option<(i32, vk::PhysicalDevice, u32, String, f64, bool)> = None;
    for pd in devices {
        // SAFETY: `pd` came directly from `enumerate_physical_devices`.
        let props = unsafe { instance.get_physical_device_properties(pd) };
        // SAFETY: `pd` came directly from `enumerate_physical_devices`.
        let qf_props = unsafe { instance.get_physical_device_queue_family_properties(pd) };
        let Some((q_idx, q_info)) = qf_props
            .iter()
            .enumerate()
            .find(|(_, q)| q.queue_flags.contains(vk::QueueFlags::GRAPHICS))
        else {
            continue;
        };

        let score = match props.device_type {
            vk::PhysicalDeviceType::DISCRETE_GPU => 3,
            vk::PhysicalDeviceType::INTEGRATED_GPU => 2,
            vk::PhysicalDeviceType::VIRTUAL_GPU => 1,
            _ => 0,
        };
        let name = props
            .device_name_as_c_str()
            .map(|c| c.to_string_lossy().into_owned())
            .unwrap_or_else(|_| String::from("unknown"));
        let ts_period = f64::from(props.limits.timestamp_period);
        let ts_supported = q_info.timestamp_valid_bits > 0 && ts_period > 0.0;

        if best.as_ref().is_none_or(|(b_score, ..)| score > *b_score) {
            best = Some((score, pd, q_idx as u32, name, ts_period, ts_supported));
        }
    }

    best.map(|(_, pd, q, n, p, ts)| (pd, q, n, p, ts))
        .ok_or_else(|| String::from("no Vulkan device with a graphics queue found"))
}

fn init_vulkan(mesh: &CaveMesh, width: u32, height: u32) -> Result<VulkanContext, String> {
    VALIDATION_ERRORS.store(0, Ordering::Relaxed);
    VALIDATION_WARNINGS.store(0, Ordering::Relaxed);

    // SAFETY: Loads the system Vulkan loader (`libvulkan.so.1`).
    let entry = unsafe { ash::Entry::load() }.map_err(|e| format!("Vulkan loader error: {e}"))?;
    let app_name = CString::new("apge-bench").map_err(|e| format!("CString error: {e}"))?;
    let app_info = vk::ApplicationInfo::default()
        .application_name(&app_name)
        .application_version(vk::make_api_version(0, 0, 1, 0))
        .engine_name(&app_name)
        .engine_version(vk::make_api_version(0, 0, 1, 0))
        .api_version(vk::API_VERSION_1_2);

    let enable_validation = cfg!(debug_assertions);
    let mut layers: Vec<*const i8> = Vec::new();
    let mut exts: Vec<*const i8> = Vec::new();
    if enable_validation {
        // SAFETY: `entry` is loaded.
        let avail_layers = unsafe { entry.enumerate_instance_layer_properties() }
            .map_err(|e| format!("enumerate_instance_layer_properties: {e}"))?;
        let has_validation = avail_layers.iter().any(|l| {
            l.layer_name_as_c_str()
                .is_ok_and(|name| name == VALIDATION_LAYER)
        });
        if !has_validation {
            return Err(String::from(
                "VK_LAYER_KHRONOS_validation required in debug builds but not found",
            ));
        }
        layers.push(VALIDATION_LAYER.as_ptr());
        exts.push(debug_utils::NAME.as_ptr());
    }

    let mut debug_create_info = vk::DebugUtilsMessengerCreateInfoEXT::default()
        .message_severity(
            vk::DebugUtilsMessageSeverityFlagsEXT::WARNING
                | vk::DebugUtilsMessageSeverityFlagsEXT::ERROR,
        )
        .message_type(
            vk::DebugUtilsMessageTypeFlagsEXT::GENERAL
                | vk::DebugUtilsMessageTypeFlagsEXT::VALIDATION
                | vk::DebugUtilsMessageTypeFlagsEXT::PERFORMANCE,
        )
        .pfn_user_callback(Some(vulkan_debug_callback));

    let mut inst_info = vk::InstanceCreateInfo::default()
        .application_info(&app_info)
        .enabled_layer_names(&layers)
        .enabled_extension_names(&exts);
    if enable_validation {
        inst_info = inst_info.push_next(&mut debug_create_info);
    }

    // SAFETY: `inst_info` and all referenced pointers remain alive during creation.
    let instance = unsafe { entry.create_instance(&inst_info, None) }
        .map_err(|e| format!("create_instance: {e}"))?;

    let (debug_loader, debug_messenger) = if enable_validation {
        let loader = debug_utils::Instance::new(&entry, &instance);
        // SAFETY: `debug_create_info` callback signature matches Vulkan ABI.
        let messenger = unsafe { loader.create_debug_utils_messenger(&debug_create_info, None) }
            .map_err(|e| format!("create_debug_utils_messenger: {e}"))?;
        (Some(loader), Some(messenger))
    } else {
        (None, None)
    };

    let (physical_device, queue_family, device_name, timestamp_period_ns, timestamp_supported) =
        select_physical_device(&instance)?;

    let priorities = [1.0_f32];
    let queue_info = [vk::DeviceQueueCreateInfo::default()
        .queue_family_index(queue_family)
        .queue_priorities(&priorities)];
    let dev_info = vk::DeviceCreateInfo::default().queue_create_infos(&queue_info);
    // SAFETY: `queue_family` was verified to support graphics on `physical_device`.
    let device = unsafe { instance.create_device(physical_device, &dev_info, None) }
        .map_err(|e| format!("create_device: {e}"))?;
    // SAFETY: Queue index 0 was requested in `queue_info`.
    let queue = unsafe { device.get_device_queue(queue_family, 0) };

    let pool_info = vk::CommandPoolCreateInfo::default()
        .queue_family_index(queue_family)
        .flags(vk::CommandPoolCreateFlags::RESET_COMMAND_BUFFER);
    // SAFETY: Valid queue family index.
    let command_pool = unsafe { device.create_command_pool(&pool_info, None) }
        .map_err(|e| format!("create_command_pool: {e}"))?;

    let cmd_alloc = vk::CommandBufferAllocateInfo::default()
        .command_pool(command_pool)
        .level(vk::CommandBufferLevel::PRIMARY)
        .command_buffer_count(1);
    // SAFETY: Valid command pool, allocating 1 primary buffer.
    let command_buffer = unsafe { device.allocate_command_buffers(&cmd_alloc) }
        .map_err(|e| format!("allocate_command_buffers: {e}"))?[0];

    let fence_info = vk::FenceCreateInfo::default();
    // SAFETY: Standard fence creation on valid device.
    let fence =
        unsafe { device.create_fence(&fence_info, None) }.map_err(|e| format!("fence: {e}"))?;

    let query_pool = if timestamp_supported {
        let qp_info = vk::QueryPoolCreateInfo::default()
            .query_type(vk::QueryType::TIMESTAMP)
            .query_count(2);
        // SAFETY: Device supports timestamp queries on the chosen queue family.
        Some(
            unsafe { device.create_query_pool(&qp_info, None) }
                .map_err(|e| format!("create_query_pool: {e}"))?,
        )
    } else {
        None
    };

    let color_format = vk::Format::R8G8B8A8_UNORM;
    let depth_format = vk::Format::D32_SFLOAT;

    let color_img = create_image_2d(
        &instance,
        physical_device,
        &device,
        ImageSpec {
            width,
            height,
            format: color_format,
            usage: vk::ImageUsageFlags::COLOR_ATTACHMENT | vk::ImageUsageFlags::TRANSFER_SRC,
            aspect: vk::ImageAspectFlags::COLOR,
        },
    )?;
    let depth_img = create_image_2d(
        &instance,
        physical_device,
        &device,
        ImageSpec {
            width,
            height,
            format: depth_format,
            usage: vk::ImageUsageFlags::DEPTH_STENCIL_ATTACHMENT,
            aspect: vk::ImageAspectFlags::DEPTH,
        },
    )?;

    let attachments = [
        vk::AttachmentDescription::default()
            .format(color_format)
            .samples(vk::SampleCountFlags::TYPE_1)
            .load_op(vk::AttachmentLoadOp::CLEAR)
            .store_op(vk::AttachmentStoreOp::STORE)
            .stencil_load_op(vk::AttachmentLoadOp::DONT_CARE)
            .stencil_store_op(vk::AttachmentStoreOp::DONT_CARE)
            .initial_layout(vk::ImageLayout::UNDEFINED)
            .final_layout(vk::ImageLayout::TRANSFER_SRC_OPTIMAL),
        vk::AttachmentDescription::default()
            .format(depth_format)
            .samples(vk::SampleCountFlags::TYPE_1)
            .load_op(vk::AttachmentLoadOp::CLEAR)
            .store_op(vk::AttachmentStoreOp::DONT_CARE)
            .stencil_load_op(vk::AttachmentLoadOp::DONT_CARE)
            .stencil_store_op(vk::AttachmentStoreOp::DONT_CARE)
            .initial_layout(vk::ImageLayout::UNDEFINED)
            .final_layout(vk::ImageLayout::DEPTH_STENCIL_ATTACHMENT_OPTIMAL),
    ];
    let color_ref = [vk::AttachmentReference::default()
        .attachment(0)
        .layout(vk::ImageLayout::COLOR_ATTACHMENT_OPTIMAL)];
    let depth_ref = vk::AttachmentReference::default()
        .attachment(1)
        .layout(vk::ImageLayout::DEPTH_STENCIL_ATTACHMENT_OPTIMAL);
    let subpass = [vk::SubpassDescription::default()
        .pipeline_bind_point(vk::PipelineBindPoint::GRAPHICS)
        .color_attachments(&color_ref)
        .depth_stencil_attachment(&depth_ref)];
    let rp_info = vk::RenderPassCreateInfo::default()
        .attachments(&attachments)
        .subpasses(&subpass);
    // SAFETY: Attachments and subpass references match indices 0 and 1.
    let render_pass = unsafe { device.create_render_pass(&rp_info, None) }
        .map_err(|e| format!("create_render_pass: {e}"))?;

    let fb_attachments = [color_img.view, depth_img.view];
    let fb_info = vk::FramebufferCreateInfo::default()
        .render_pass(render_pass)
        .attachments(&fb_attachments)
        .width(width)
        .height(height)
        .layers(1);
    // SAFETY: Image views match render pass attachment formats and dimensions.
    let framebuffer = unsafe { device.create_framebuffer(&fb_info, None) }
        .map_err(|e| format!("create_framebuffer: {e}"))?;

    let vert_mod = create_shader_module(&device, VERT_SPV)?;
    let frag_mod = match create_shader_module(&device, FRAG_SPV) {
        Ok(m) => m,
        Err(e) => {
            // SAFETY: Destroy `vert_mod` on error.
            unsafe { device.destroy_shader_module(vert_mod, None) };
            return Err(e);
        }
    };

    let entry_main = c"main";
    let shader_stages = [
        vk::PipelineShaderStageCreateInfo::default()
            .stage(vk::ShaderStageFlags::VERTEX)
            .module(vert_mod)
            .name(entry_main),
        vk::PipelineShaderStageCreateInfo::default()
            .stage(vk::ShaderStageFlags::FRAGMENT)
            .module(frag_mod)
            .name(entry_main),
    ];

    let binding_desc = [vk::VertexInputBindingDescription::default()
        .binding(0)
        .stride(size_of::<Vertex>() as u32)
        .input_rate(vk::VertexInputRate::VERTEX)];
    let attr_desc = [
        vk::VertexInputAttributeDescription::default()
            .binding(0)
            .location(0)
            .format(vk::Format::R32G32B32_SFLOAT)
            .offset(0),
        vk::VertexInputAttributeDescription::default()
            .binding(0)
            .location(1)
            .format(vk::Format::R32G32B32_SFLOAT)
            .offset(12),
        vk::VertexInputAttributeDescription::default()
            .binding(0)
            .location(2)
            .format(vk::Format::R32G32B32_SFLOAT)
            .offset(24),
    ];
    let vertex_input = vk::PipelineVertexInputStateCreateInfo::default()
        .vertex_binding_descriptions(&binding_desc)
        .vertex_attribute_descriptions(&attr_desc);
    let input_assembly = vk::PipelineInputAssemblyStateCreateInfo::default()
        .topology(vk::PrimitiveTopology::TRIANGLE_LIST);

    let viewport = [vk::Viewport::default()
        .x(0.0)
        .y(0.0)
        .width(width as f32)
        .height(height as f32)
        .min_depth(0.0)
        .max_depth(1.0)];
    let scissor = [vk::Rect2D::default().extent(vk::Extent2D { width, height })];
    let viewport_state = vk::PipelineViewportStateCreateInfo::default()
        .viewports(&viewport)
        .scissors(&scissor);
    let raster = vk::PipelineRasterizationStateCreateInfo::default()
        .polygon_mode(vk::PolygonMode::FILL)
        .cull_mode(vk::CullModeFlags::NONE)
        .front_face(vk::FrontFace::COUNTER_CLOCKWISE)
        .line_width(1.0);
    let multisample = vk::PipelineMultisampleStateCreateInfo::default()
        .rasterization_samples(vk::SampleCountFlags::TYPE_1);
    let depth_stencil = vk::PipelineDepthStencilStateCreateInfo::default()
        .depth_test_enable(true)
        .depth_write_enable(true)
        .depth_compare_op(vk::CompareOp::LESS);
    let blend_att = [vk::PipelineColorBlendAttachmentState::default()
        .color_write_mask(vk::ColorComponentFlags::RGBA)];
    let blend = vk::PipelineColorBlendStateCreateInfo::default().attachments(&blend_att);

    let push_range = [vk::PushConstantRange::default()
        .stage_flags(vk::ShaderStageFlags::VERTEX)
        .offset(0)
        .size(size_of::<[[f32; 4]; 4]>() as u32)];
    let layout_info = vk::PipelineLayoutCreateInfo::default().push_constant_ranges(&push_range);
    // SAFETY: Valid push constant range matching `shaders/cave.vert`.
    let pipeline_layout = unsafe { device.create_pipeline_layout(&layout_info, None) }
        .map_err(|e| format!("create_pipeline_layout: {e}"))?;

    let pipe_info = [vk::GraphicsPipelineCreateInfo::default()
        .stages(&shader_stages)
        .vertex_input_state(&vertex_input)
        .input_assembly_state(&input_assembly)
        .viewport_state(&viewport_state)
        .rasterization_state(&raster)
        .multisample_state(&multisample)
        .depth_stencil_state(&depth_stencil)
        .color_blend_state(&blend)
        .layout(pipeline_layout)
        .render_pass(render_pass)
        .subpass(0)];

    // SAFETY: All referenced pipeline state structs and shader modules are valid.
    let pipeline =
        unsafe { device.create_graphics_pipelines(vk::PipelineCache::null(), &pipe_info, None) }
            .map_err(|(_, e)| format!("create_graphics_pipelines: {e}"))?[0];

    // SAFETY: Shader modules are no longer needed once pipeline creation finishes.
    unsafe {
        device.destroy_shader_module(vert_mod, None);
        device.destroy_shader_module(frag_mod, None);
    }

    let vert_byte_len = size_of_val(mesh.vertices.as_slice());
    // SAFETY: `Vertex` is `#[repr(C)]` POD containing only `f32` arrays.
    let vert_bytes =
        unsafe { slice::from_raw_parts(mesh.vertices.as_ptr().cast::<u8>(), vert_byte_len) };
    let idx_byte_len = size_of_val(mesh.indices.as_slice());
    // SAFETY: `u32` is POD.
    let idx_bytes =
        unsafe { slice::from_raw_parts(mesh.indices.as_ptr().cast::<u8>(), idx_byte_len) };

    let host_coherent =
        vk::MemoryPropertyFlags::HOST_VISIBLE | vk::MemoryPropertyFlags::HOST_COHERENT;
    let vertex_buf = create_buffer_with_data(
        &instance,
        physical_device,
        &device,
        vk::BufferUsageFlags::VERTEX_BUFFER,
        host_coherent,
        vert_byte_len as u64,
        Some(vert_bytes),
    )?;
    let index_buf = create_buffer_with_data(
        &instance,
        physical_device,
        &device,
        vk::BufferUsageFlags::INDEX_BUFFER,
        host_coherent,
        idx_byte_len as u64,
        Some(idx_bytes),
    )?;

    let readback_size = u64::from(width)
        .checked_mul(u64::from(height))
        .and_then(|px| px.checked_mul(4))
        .ok_or_else(|| String::from("readback buffer size overflow"))?;
    let readback_buf = create_buffer_with_data(
        &instance,
        physical_device,
        &device,
        vk::BufferUsageFlags::TRANSFER_DST,
        host_coherent,
        readback_size,
        None,
    )?;

    Ok(VulkanContext {
        _entry: entry,
        instance,
        debug_loader,
        debug_messenger,
        physical_device,
        device_name,
        timestamp_period_ns,
        device,
        queue,
        command_pool,
        command_buffer,
        fence,
        query_pool,
        render_pass,
        pipeline_layout,
        pipeline,
        color_img,
        depth_img,
        framebuffer,
        vertex_buf,
        index_buf,
        readback_buf,
        index_count: mesh.indices.len() as u32,
    })
}

fn write_ppm_rgb(path: &Path, width: u32, height: u32, rgba: &[u8]) -> Result<(), String> {
    let expected = (width as usize)
        .checked_mul(height as usize)
        .and_then(|px| px.checked_mul(4))
        .ok_or_else(|| String::from("image byte length overflow"))?;
    if rgba.len() < expected {
        return Err(String::from("RGBA readback buffer shorter than expected"));
    }
    if let Some(parent) = path.parent()
        && !parent.as_os_str().is_empty()
    {
        std::fs::create_dir_all(parent)
            .map_err(|e| format!("failed to create preview dir {}: {e}", parent.display()))?;
    }
    let file = File::create(path).map_err(|e| format!("failed to create preview file: {e}"))?;
    let mut writer = BufWriter::new(file);
    writeln!(writer, "P6\n{width} {height}\n255")
        .map_err(|e| format!("failed to write PPM header: {e}"))?;
    for px in rgba[..expected].as_chunks::<4>().0 {
        writer
            .write_all(&px[..3])
            .map_err(|e| format!("failed to write PPM pixels: {e}"))?;
    }
    writer
        .flush()
        .map_err(|e| format!("failed to flush PPM file: {e}"))
}

/// Camera placement used for headless baseline and preview renders.
#[derive(Debug, Clone, Copy)]
pub struct CameraView {
    /// Camera eye position.
    pub eye: [f32; 3],
    /// Look-at target position.
    pub target: [f32; 3],
}

/// Renders the deterministic cave mesh offscreen for `frames` iterations and returns metrics.
pub fn run_cave_baseline(
    mesh: &CaveMesh,
    width: u32,
    height: u32,
    frames: u64,
    preview_path: Option<&Path>,
) -> Result<RenderReport, String> {
    run_mesh_baseline(mesh, width, height, frames, None, preview_path)
}

/// Renders any `CaveMesh` offscreen with an optional fixed camera and saves a `.ppm` preview.
pub fn run_mesh_baseline(
    mesh: &CaveMesh,
    width: u32,
    height: u32,
    frames: u64,
    fixed_camera: Option<CameraView>,
    preview_path: Option<&Path>,
) -> Result<RenderReport, String> {
    let ctx = init_vulkan(mesh, width, height)?;
    let _ = ctx.physical_device;
    let aspect = (width as f32) / (height as f32);
    let proj = perspective_vulkan(65.0_f32.to_radians(), aspect, 0.2, 80.0);

    let clear_values = [
        vk::ClearValue {
            color: vk::ClearColorValue {
                float32: [0.03, 0.035, 0.045, 1.0],
            },
        },
        vk::ClearValue {
            depth_stencil: vk::ClearDepthStencilValue {
                depth: 1.0,
                stencil: 0,
            },
        },
    ];

    let mut total_cpu_ms = 0.0_f64;
    let mut total_gpu_ms = 0.0_f64;
    let mut gpu_samples = 0_u64;

    for frame in 0..frames {
        let is_last = frame + 1 == frames;
        let t = (frame as f32) / (frames.max(1) as f32);
        let (eye, target) = if let Some(cam) = fixed_camera {
            (cam.eye, cam.target)
        } else {
            let z_eye = 1.5 - t * 6.0;
            (
                [0.4 * (t * std::f32::consts::PI).sin(), -0.1, z_eye],
                [0.0, -0.15, z_eye - 12.0],
            )
        };
        let view = look_at(eye, target, [0.0, 1.0, 0.0]);
        let mvp = mat4_mul(proj, view);
        // SAFETY: `mvp` is `[[f32; 4]; 4]` POD (64 bytes).
        let push_bytes =
            unsafe { slice::from_raw_parts(mvp.as_ptr().cast::<u8>(), size_of_val(&mvp)) };

        let frame_start = Instant::now();
        // SAFETY: Command buffer is idle after fence wait at the end of each iteration.
        unsafe {
            ctx.device
                .reset_command_buffer(ctx.command_buffer, vk::CommandBufferResetFlags::empty())
                .map_err(|e| format!("reset_command_buffer: {e}"))?;
            let begin = vk::CommandBufferBeginInfo::default()
                .flags(vk::CommandBufferUsageFlags::ONE_TIME_SUBMIT);
            ctx.device
                .begin_command_buffer(ctx.command_buffer, &begin)
                .map_err(|e| format!("begin_command_buffer: {e}"))?;

            if let Some(qp) = ctx.query_pool {
                ctx.device
                    .cmd_reset_query_pool(ctx.command_buffer, qp, 0, 2);
                ctx.device.cmd_write_timestamp(
                    ctx.command_buffer,
                    vk::PipelineStageFlags::TOP_OF_PIPE,
                    qp,
                    0,
                );
            }

            let rp_begin = vk::RenderPassBeginInfo::default()
                .render_pass(ctx.render_pass)
                .framebuffer(ctx.framebuffer)
                .render_area(vk::Rect2D::default().extent(vk::Extent2D { width, height }))
                .clear_values(&clear_values);
            ctx.device.cmd_begin_render_pass(
                ctx.command_buffer,
                &rp_begin,
                vk::SubpassContents::INLINE,
            );
            ctx.device.cmd_bind_pipeline(
                ctx.command_buffer,
                vk::PipelineBindPoint::GRAPHICS,
                ctx.pipeline,
            );
            ctx.device.cmd_push_constants(
                ctx.command_buffer,
                ctx.pipeline_layout,
                vk::ShaderStageFlags::VERTEX,
                0,
                push_bytes,
            );
            ctx.device.cmd_bind_vertex_buffers(
                ctx.command_buffer,
                0,
                &[ctx.vertex_buf.buffer],
                &[0],
            );
            ctx.device.cmd_bind_index_buffer(
                ctx.command_buffer,
                ctx.index_buf.buffer,
                0,
                vk::IndexType::UINT32,
            );
            ctx.device
                .cmd_draw_indexed(ctx.command_buffer, ctx.index_count, 1, 0, 0, 0);
            ctx.device.cmd_end_render_pass(ctx.command_buffer);

            if let Some(qp) = ctx.query_pool {
                ctx.device.cmd_write_timestamp(
                    ctx.command_buffer,
                    vk::PipelineStageFlags::BOTTOM_OF_PIPE,
                    qp,
                    1,
                );
            }

            if is_last && preview_path.is_some() {
                let region = [vk::BufferImageCopy::default()
                    .image_subresource(vk::ImageSubresourceLayers {
                        aspect_mask: vk::ImageAspectFlags::COLOR,
                        mip_level: 0,
                        base_array_layer: 0,
                        layer_count: 1,
                    })
                    .image_extent(vk::Extent3D {
                        width,
                        height,
                        depth: 1,
                    })];
                ctx.device.cmd_copy_image_to_buffer(
                    ctx.command_buffer,
                    ctx.color_img.image,
                    vk::ImageLayout::TRANSFER_SRC_OPTIMAL,
                    ctx.readback_buf.buffer,
                    &region,
                );
            }

            ctx.device
                .end_command_buffer(ctx.command_buffer)
                .map_err(|e| format!("end_command_buffer: {e}"))?;

            let cmd_bufs = [ctx.command_buffer];
            let submit = [vk::SubmitInfo::default().command_buffers(&cmd_bufs)];
            ctx.device
                .queue_submit(ctx.queue, &submit, ctx.fence)
                .map_err(|e| format!("queue_submit: {e}"))?;
            ctx.device
                .wait_for_fences(&[ctx.fence], true, 5_000_000_000)
                .map_err(|e| format!("wait_for_fences: {e}"))?;
            ctx.device
                .reset_fences(&[ctx.fence])
                .map_err(|e| format!("reset_fences: {e}"))?;
        }
        total_cpu_ms += frame_start.elapsed().as_secs_f64() * 1_000.0;

        if let Some(qp) = ctx.query_pool {
            let mut timestamps = [0_u64; 2];
            // SAFETY: Fence wait guaranteed both timestamps were written.
            let res = unsafe {
                ctx.device.get_query_pool_results(
                    qp,
                    0,
                    &mut timestamps,
                    vk::QueryResultFlags::TYPE_64 | vk::QueryResultFlags::WAIT,
                )
            };
            if res.is_ok() && timestamps[1] >= timestamps[0] {
                let delta_ns = ((timestamps[1] - timestamps[0]) as f64) * ctx.timestamp_period_ns;
                total_gpu_ms += delta_ns / 1_000_000.0;
                gpu_samples += 1;
            }
        }
    }

    if let Some(path) = preview_path {
        let byte_len = (width as usize) * (height as usize) * 4;
        // SAFETY: Last frame fence completed, so `readback_buf` is safe to read on host.
        unsafe {
            let mapped = ctx
                .device
                .map_memory(
                    ctx.readback_buf.memory,
                    0,
                    byte_len as u64,
                    vk::MemoryMapFlags::empty(),
                )
                .map_err(|e| format!("map readback: {e}"))?;
            let bytes = slice::from_raw_parts(mapped.cast::<u8>(), byte_len);
            let write_res = write_ppm_rgb(path, width, height, bytes);
            ctx.device.unmap_memory(ctx.readback_buf.memory);
            write_res?;
        }
    }

    let validation_errors = VALIDATION_ERRORS.load(Ordering::Relaxed);
    let validation_warnings = VALIDATION_WARNINGS.load(Ordering::Relaxed);
    if cfg!(debug_assertions) && validation_errors > 0 {
        return Err(format!(
            "Vulkan validation layer reported {validation_errors} error(s)"
        ));
    }

    let denom = frames.max(1) as f64;
    Ok(RenderReport {
        device_name: ctx.device_name.clone(),
        frames,
        cpu_ms_avg: total_cpu_ms / denom,
        gpu_ms_avg: if gpu_samples > 0 {
            total_gpu_ms / (gpu_samples as f64)
        } else {
            0.0
        },
        vertices: mesh.vertices.len() as u64,
        triangles: (mesh.indices.len() / 3) as u64,
        validation_errors,
        validation_warnings,
    })
}

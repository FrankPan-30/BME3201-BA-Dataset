#pragma once
#include <Wire.h>
#include <math.h>
#include <freertos/FreeRTOS.h>
#include <freertos/task.h>
#include <freertos/queue.h>

// Independently poll the two I2C controllers on core 0. Only the Arduino
// loop writes to Serial, so ADC and IMU lines cannot interleave.
struct ImuFrame {
  uint32_t sequence;
  uint32_t startUs;
  uint8_t mask;
  float values[18];
  char line[256];
  uint16_t length;
};
static TwoWire *const imuBuses[3]={&Wire,&Wire,&Wire1};
static const uint8_t imuAddresses[3]={0x68,0x69,0x68};
static bool imuConfigured[3]={false,false,false};
static volatile uint32_t imuReadFailures[3]={0,0,0};
static volatile uint32_t imuReadRetries[3]={0,0,0};
static QueueHandle_t imuQueue=nullptr;
static TaskHandle_t imuTaskHandle=nullptr;

static bool imuWrite(int index,uint8_t reg,uint8_t value) {
  TwoWire &bus=*imuBuses[index];
  bus.beginTransmission(imuAddresses[index]);bus.write(reg);bus.write(value);
  return bus.endTransmission()==0;
}
static bool imuRead(int index,uint8_t reg,uint8_t *out,uint8_t count) {
  TwoWire &bus=*imuBuses[index];
  bus.beginTransmission(imuAddresses[index]);bus.write(reg);
  if(bus.endTransmission(false)!=0)return false;
  if(bus.requestFrom(imuAddresses[index],size_t(count),true)!=count){
    while(bus.available())bus.read();return false;
  }
  if(bus.available()!=count){while(bus.available())bus.read();return false;}
  for(uint8_t i=0;i<count;++i){int value=bus.read();if(value<0)return false;out[i]=value;}
  // A complete zero register burst includes temperature as well as motion.
  // Retry this suspect bus result; do not turn it into a valid stationary pose.
  if(reg==0x3B&&count==14){
    bool allZero=true;for(uint8_t j=0;j<14;++j)allZero &= out[j]==0;
    if(allZero)return false;
  }
  // Repeated 0xFF/0xFE gyro bytes were observed on the bench. Treat these
  // implausible sentinel patterns as suspect and retry, never as live motion.
  if(reg==0x3B&&count==14&&(out[8]==0xFF||out[8]==0xFE)){
    bool repeated=true;for(uint8_t j=9;j<14;++j)repeated &= out[j]==out[8];
    if(repeated)return false;
  }
  return true;
}
static int16_t imuSigned16(const uint8_t *p) {
  return int16_t((uint16_t(p[0])<<8)|p[1]);
}
static void configureIMUsOnCore0() {
  bool bus0=Wire.begin(1,2,100000),bus1=Wire1.begin(4,5,100000);
  Wire.setTimeOut(20);Wire1.setTimeOut(20);
  Serial.printf("# IMU_BUSES bus0=%u SDA=1 SCL=2; bus1=%u SDA=4 SCL=5\n",bus0,bus1);
  for(int i=0;i<3;++i){
    uint8_t id=0;
    bool found=(i<2?bus0:bus1)&&imuRead(i,0x75,&id,1);
    Serial.printf("# IMU%d bus=%d address=0x%02X WHO_AM_I=0x%02X %s\n",i+1,i==2?1:0,imuAddresses[i],id,found?"ACK":"NO_ACK");
    if(!found||id!=0x68)continue;
    bool ok=imuWrite(i,0x6B,0x80);delay(100);
    ok &= imuWrite(i,0x6B,0x01);delay(100);
    ok &= imuWrite(i,0x6C,0x00);ok &= imuWrite(i,0x1A,0x03);
    ok &= imuWrite(i,0x19,9);ok &= imuWrite(i,0x1B,0x08);ok &= imuWrite(i,0x1C,0x00);
    imuConfigured[i]=ok;
    Serial.printf("# IMU%d %s\n",i+1,ok?"READY":"CONFIG_FAILED");
  }
}
// Allocate I2C interrupts on the acquisition core, away from the SPI loop.
static volatile bool imuInitDone=false;
static void imuInitTask(void *){configureIMUsOnCore0();imuInitDone=true;vTaskDelete(nullptr);}
static void initializeIMUs(){
  if(xTaskCreatePinnedToCore(imuInitTask,"I2CInit",6144,nullptr,1,nullptr,0)!=pdPASS){
    Serial.println("# ERROR IMU_INIT_TASK");return;
  }
  while(!imuInitDone)delay(1);
}
static void imuTask(void *) {
  TickType_t wake=xTaskGetTickCount();uint32_t sequence=0;
  for(;;){
    ImuFrame frame{};frame.sequence=sequence++;frame.startUs=micros();
    for(float &value:frame.values)value=NAN;
    for(int i=0;i<3;++i){
      if(!imuConfigured[i])continue;
      uint8_t bytes[14];
      if(!imuRead(i,0x3B,bytes,14)){
        ++imuReadRetries[i];delayMicroseconds(200);
        if(!imuRead(i,0x3B,bytes,14)){++imuReadFailures[i];continue;}
      }
      for(int axis=0;axis<3;++axis){
        frame.values[i*6+axis]=imuSigned16(bytes+axis*2)/16384.0f;
        frame.values[i*6+axis+3]=imuSigned16(bytes+8+axis*2)/65.5f;
      }
      frame.mask|=1u<<i;
    }
    int used=snprintf(frame.line,sizeof(frame.line),"I,%lu,%lu,%u",(unsigned long)frame.sequence,(unsigned long)frame.startUs,frame.mask);
    for(float value:frame.values)used+=snprintf(frame.line+used,sizeof(frame.line)-used,",%.3f",value);
    frame.line[used++]='\n';frame.length=used;
    // Latest frame only. Any skipped host-output frame is visible in sequence.
    xQueueOverwrite(imuQueue,&frame);
    vTaskDelayUntil(&wake,pdMS_TO_TICKS(10));
  }
}
static void startIMUAcquisition() {
  imuQueue=xQueueCreate(1,sizeof(ImuFrame));
  if(!imuQueue){Serial.println("# ERROR IMU_QUEUE_ALLOCATION");return;}
  if(xTaskCreatePinnedToCore(imuTask,"IMU100Hz",6144,nullptr,1,&imuTaskHandle,0)!=pdPASS){
    Serial.println("# ERROR IMU_TASK_START");vQueueDelete(imuQueue);imuQueue=nullptr;
  }
}
static void serviceIMUOutput() {
  if(!imuQueue)return;
  if(Serial.availableForWrite()<256)return;
  ImuFrame frame;
  if(xQueueReceive(imuQueue,&frame,0)!=pdTRUE)return;
  Serial.write(reinterpret_cast<const uint8_t *>(frame.line),frame.length);
}

static void printIMUStats() {
  Serial.printf("# IMU_STATS configured=%u%u%u read_failures=%lu,%lu,%lu read_retries=%lu,%lu,%lu\n",imuConfigured[0],imuConfigured[1],imuConfigured[2],
    (unsigned long)imuReadFailures[0],(unsigned long)imuReadFailures[1],(unsigned long)imuReadFailures[2],(unsigned long)imuReadRetries[0],(unsigned long)imuReadRetries[1],(unsigned long)imuReadRetries[2]);
}
